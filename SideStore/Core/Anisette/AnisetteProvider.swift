//
//  AnisetteProvider.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

enum AnisetteProvider {
    static func fetch(handler: AnisetteServerHandler? = nil) async throws -> ALTAnisetteData {
        if UserDefaults.standard.useOnDeviceAnisette {
            debugLog("[AnisetteProvider] Fetching anisette via On-Device Anisette (ODA)...")
            do {
                return try await OnDeviceAnisetteManager.shared.fetchAnisetteData()
            } catch {
                // NVD 1.2 build 4: lỗi ADI local (-45063 "Pending ADI
                // session" hay -45061 "Device not provisioned") — ODA
                // không lấy được dữ liệu Anisette trên máy. Build 6
                // chỉ fallback ở SignInOperation.getAnisetteData()
                // nên lỗi vẫn lọt thô ra màn hình qua đường khác:
                // fetchTeam() sau khi đăng nhập xong gọi
                // AuthManager.getAuthenticatedSession() -> fetch()
                // lại, gặp lại -45061 và ném thẳng không bọc (gặp
                // đúng trên máy test cài mới qua iLoader, adi.pb cũ
                // đã mất — giống upstream SideStore issue #1501).
                // Fallback ngay sang máy chủ remote đúng 1 lần cho
                // lần gọi này (không thử lại ODA, không xoá adi.pb)
                // để mọi nơi gọi fetch() đều được hưởng. Remote
                // cũng thất bại thì bọc thành
                // AnisetteProvisioningError tiếng Việt (giữ lỗi gốc
                // bên trong) để không còn đường nào hiện chuỗi thô
                // của AnisetteKit; getAnisetteData() giữ nhánh riêng
                // làm lưới an toàn thứ hai.
                let odaError = error
                if SignInOperation.AnisetteProvisioningError.isLocalADIError(odaError) {
                    debugLog("[AnisetteProvider] On-Device Anisette failed with local ADI error (\(odaError.localizedDescription)). Falling back to remote server once for this call...")
                    do {
                        return try await fetchRemote(handler: handler, odaAlreadyAttempted: true)
                    } catch {
                        throw SignInOperation.AnisetteProvisioningError(underlyingError: odaError)
                    }
                }
                debugLog("[AnisetteProvider] On-Device Anisette failed (\(odaError.localizedDescription)). Falling back to remote server...")
                return try await fetchRemote(handler: handler, odaAlreadyAttempted: true)
            }
        } else {
            debugLog("[AnisetteProvider] Fetching anisette via remote server...")
            return try await fetchRemote(handler: handler)
        }
    }

    // NOTE (NVD 1.1 build 4, P2): fetchRemote cố ý để internal (không private)
    // để SignInOperation fallback sang máy chủ remote đúng 1 lần khi ODA gặp
    // lỗi 401 cấp chứng chỉ máy. Không đổi server hay mặc định nào ở đây.
    //
    // NVD 1.2 build 1 (port y tuong SuperStore, giu nguyen cuoc goi SideSign
    // fetchAnisetteDataWithFailover — KHONG copy vong lap app-layer cua
    // SuperStore de khoi failover kep):
    // - Luot 2: chi khi loi thuoc dang may chu chet (.serverUnavailable /
    //   .endpointUnavailable), lam moi danh sach (syncOnFailureIfNeeded,
    //   gioi han 15 phut san co) roi quet lai dung 1 lan. Khong chay sau
    //   401 hay loi ADI local.
    // - Fallback remote -> ODA: chi khi ODA chua duoc thu trong lan goi
    //   nay, ODA san sang, va loi thuoc dang may chu chet.
    // - Loi cuoi: doi loi may chu chet thanh OperationError tieng Viet
    //   "da thu het may chu"; loi khac (401, ADI local...) nem nguyen dang
    //   de getAnisetteData xu ly theo build 4/6.
    // - Ngan sach: moi lan goi fetchRemote toi da 2 luot quet; vong thu lai
    //   dang nhap (SignInOperation.signIn) chi lay tu may chu thanh cong
    //   gan nhat qua fetchFromServer, khong quet lai ca danh sach — tong
    //   cong toi da 2 luot quet moi lan dang nhap.
    static func fetchRemote(handler: AnisetteServerHandler? = nil, odaAlreadyAttempted: Bool = false) async throws -> ALTAnisetteData {
        try Task.checkCancellation()

        var serverUrlStrings = await AnisetteServersManager.shared.getActiveServerURLs()
        // NVD Sideload 1.0 build 5: danh sach cuc bo rong (may moi cai,
        // nguon dong bo mac dinh da chet) thi nap danh sach du phong da
        // kiem chung roi moi ket luan khong co server — tranh loi
        // noServersConfigured o lan dang nhap dau tien.
        if serverUrlStrings.isEmpty
        {
            await NVDAnisetteSettings.ensureFallbackServersPresent()
            serverUrlStrings = await AnisetteServersManager.shared.getActiveServerURLs()
        }
        let servers = serverUrlStrings.compactMap { URL(string: $0) }
        guard !servers.isEmpty else {
            throw AnisetteError.noServersConfigured
        }

        let lastServer = UserDefaults.standard.menuAnisetteURL
        let startIndex = servers.firstIndex(where: { $0.absoluteString == lastServer }) ?? 0

        let provider = SideSign.AnisetteDataManager.shared
        let existingBlob = AnisetteConfigManager.shared.anisetteAdiBlob.flatMap { Data(base64Encoded: $0) }
        let identifier = await AnisetteConfigManager.shared.resolveDeviceIdentifier()
        let headers = await AnisetteConfigManager.shared.makeRequestHeaders(forRemote: true)

        // Dem so may chu that bai de hien trang thai "dang thu may chu
        // khac" tu may chu thu 2 tro di (onError cua SideSign duoc goi
        // moi lan mot may chu that bai).
        final class FailedServerCounter: @unchecked Sendable {
            private var count = 0
            private let lock = NSLock()
            func increment() -> Int {
                lock.lock()
                defer { lock.unlock() }
                count += 1
                return count
            }
        }
        let failedCounter = FailedServerCounter()

        let onError: (@Sendable (Error) async throws -> Bool) = { error in
            if failedCounter.increment() > 1 {
                await handler?.anisetteStatus("Máy chủ Anisette không phản hồi. Đang thử máy chủ khác…")
            }
            if let anisetteError = error as? SideSign.AnisetteError,
               case .outdatedV1Server(let serverURL, _) = anisetteError {
                if UserDefaults.standard.defaultServerURL == serverURL.absoluteString {
                    return true
                }
                if let handler = handler {
                    let shouldContinue = try await handler.warnOutdatedAnisetteServer()
                    if shouldContinue {
                        UserDefaults.standard.defaultServerURL = serverURL.absoluteString
                    }
                    return shouldContinue
                }
            }
            return false
        }
        let onSuccess: (@Sendable (URL) -> Void) = { successfulServer in
            UserDefaults.standard.menuAnisetteURL = successfulServer.absoluteString
            debugLog("[AnisetteProvider] Successfully fetched Anisette data from \(successfulServer.absoluteString)")
        }

        // Luot 1: quet toan bo danh sach (failover san co cua SideSign).
        var lastError: Error?
        var passesRun = 0
        var attempted = 0
        let firstPassServers = UserDefaults.standard.disableAnisetteRotation ? [servers[startIndex]] : servers
        do {
            let (anisetteData, newAdiBlob) = try await provider.fetchAnisetteDataWithFailover(
                servers: firstPassServers,
                startIndex: startIndex,
                identifier: identifier,
                existingAdiBlob: existingBlob,
                headers: headers,
                onError: onError,
                onSuccess: onSuccess
            )
            passesRun = 1
            attempted += firstPassServers.count
            if let freshBlob = newAdiBlob {
                AnisetteConfigManager.shared.anisetteAdiBlob = freshBlob.base64EncodedString()
            }
            // NVD 1.2 build 2 (port lekhanh9): luu header may chu
            // tra ve de AnisetteConfigManager dung lam nguon du
            // phong khi khong co cau hinh nguoi dung.
            if !anisetteData.clientInfo.isEmpty {
                await AnisetteConfigManager.shared.saveServerHeaders([
                    "client_info": anisetteData.clientInfo,
                    "user_agent": anisetteData.userAgent,
                    "X-Apple-I-MD-RINFO": anisetteData.routingInfo
                ])
            }
            return anisetteData
        } catch {
            lastError = error
            passesRun = 1
            attempted += firstPassServers.count
        }

        // Luot 2: chi khi loi thuoc dang may chu chet — lam moi danh sach
        // roi quet lai dung 1 lan. Khong chay sau 401 hay loi ADI local.
        if let failedError = lastError,
           let classification = SignInFailure.classify(failedError),
           classification.isServerSide {
            try Task.checkCancellation()
            await handler?.anisetteStatus("Không có máy chủ Anisette nào phản hồi. Đang làm mới danh sách máy chủ và thử lại…")
            await AnisetteServersManager.shared.syncOnFailureIfNeeded()
            try await Task.sleep(nanoseconds: 1_500_000_000)
            try Task.checkCancellation()

            let refreshedUrlStrings = await AnisetteServersManager.shared.getActiveServerURLs()
            let refreshedServers = refreshedUrlStrings.compactMap { URL(string: $0) }
            if !refreshedServers.isEmpty {
                let refreshedStartIndex = refreshedServers.firstIndex(where: { $0.absoluteString == lastServer }) ?? 0
                let secondPassServers = UserDefaults.standard.disableAnisetteRotation ? [refreshedServers[refreshedStartIndex]] : refreshedServers
                do {
                    let (anisetteData, newAdiBlob) = try await provider.fetchAnisetteDataWithFailover(
                        servers: secondPassServers,
                        startIndex: refreshedStartIndex,
                        identifier: identifier,
                        existingAdiBlob: existingBlob,
                        headers: headers,
                        onError: onError,
                        onSuccess: onSuccess
                    )
                    passesRun = 2
                    attempted += secondPassServers.count
                    if let freshBlob = newAdiBlob {
                        AnisetteConfigManager.shared.anisetteAdiBlob = freshBlob.base64EncodedString()
                    }
                    // NVD 1.2 build 2 (port lekhanh9): luu header may
                    // chu tra ve (xem luot 1).
                    if !anisetteData.clientInfo.isEmpty {
                        await AnisetteConfigManager.shared.saveServerHeaders([
                            "client_info": anisetteData.clientInfo,
                            "user_agent": anisetteData.userAgent,
                            "X-Apple-I-MD-RINFO": anisetteData.routingInfo
                        ])
                    }
                    return anisetteData
                } catch {
                    lastError = error
                    passesRun = 2
                    attempted += secondPassServers.count
                }
            }
        }

        // Fallback cuoi: remote -> On-Device Anisette, chi khi ODA chua
        // duoc thu trong lan goi nay, ODA san sang, va loi thuoc dang may
        // chu chet. Khong chay sau loi ADI local hay 401.
        if !odaAlreadyAttempted,
           let failedError = lastError,
           let classification = SignInFailure.classify(failedError),
           classification.isServerSide,
           await OnDeviceAnisetteManager.shared.isReady() {
            await handler?.anisetteStatus("Máy chủ Anisette đang gặp sự cố. Đang chuyển sang On-Device Anisette…")
            do {
                return try await OnDeviceAnisetteManager.shared.fetchAnisetteData()
            } catch {
                debugLog("[AnisetteProvider] On-Device Anisette fallback failed: \(error.localizedDescription)")
                lastError = error
            }
        }

        // Loi cuoi: chi doi loi may chu chet thanh loi tieng Viet
        // "da thu het may chu"; loi khac nem nguyen dang de
        // getAnisetteData xu ly theo build 4/6. Loi ADI local
        // (-45063/-45061) khong toi duoc day tu duong ODA cua fetch()
        // nua — fetch() (build 4) da fallback sang remote ngay tai
        // cho roi; chi duong ODA du phong cuoi ham nay moi co the
        // nem loi ADI local tho ra.
        if let failedError = lastError,
           let classification = SignInFailure.classify(failedError),
           classification.isServerSide {
            debugLog("[AnisetteProvider] All Anisette servers failed (\(attempted) attempts over \(passesRun) pass(es)). Last error: \(SignInFailure.logSummary(failedError))")
            throw OperationError.anisetteServerUnavailable(attempted: attempted, lastStatusCode: classification.statusCode)
        }
        throw lastError ?? AnisetteError.allServersFailed
    }

    // NVD 1.2 build 1: lay lai Anisette chi tu mot may chu (may chu thanh
    // cong gan nhat) de vong thu lai dang nhap khong quet lai ca danh sach.
    // Dung cho SignInOperation.signIn lan thu 2-3.
    static func fetchFromServer(_ server: URL, handler: AnisetteServerHandler? = nil) async throws -> ALTAnisetteData {
        let provider = SideSign.AnisetteDataManager.shared
        let existingBlob = AnisetteConfigManager.shared.anisetteAdiBlob.flatMap { Data(base64Encoded: $0) }
        let identifier = await AnisetteConfigManager.shared.resolveDeviceIdentifier()
        let headers = await AnisetteConfigManager.shared.makeRequestHeaders(forRemote: true)

        let (anisetteData, newAdiBlob) = try await provider.fetchAnisetteData(
            mode: .remote(server: server),
            identifier: identifier,
            existingAdiBlob: existingBlob,
            headers: headers,
            onError: { error in
                if let anisetteError = error as? SideSign.AnisetteError,
                   case .outdatedV1Server(let serverURL, _) = anisetteError {
                    if UserDefaults.standard.defaultServerURL == serverURL.absoluteString {
                        return true
                    }
                    if let handler = handler {
                        let shouldContinue = try await handler.warnOutdatedAnisetteServer()
                        if shouldContinue {
                            UserDefaults.standard.defaultServerURL = serverURL.absoluteString
                        }
                        return shouldContinue
                    }
                }
                return false
            }
        )

        if let freshBlob = newAdiBlob {
            AnisetteConfigManager.shared.anisetteAdiBlob = freshBlob.base64EncodedString()
        }
        // NVD 1.2 build 2: luu header may chu tra ve (nhu
        // fetchRemote) de nguon header may chu luon moi khi dang
        // nhap thu lai tu may chu thanh cong gan nhat.
        if !anisetteData.clientInfo.isEmpty {
            await AnisetteConfigManager.shared.saveServerHeaders([
                "client_info": anisetteData.clientInfo,
                "user_agent": anisetteData.userAgent,
                "X-Apple-I-MD-RINFO": anisetteData.routingInfo
            ])
        }
        UserDefaults.standard.menuAnisetteURL = server.absoluteString
        return anisetteData
    }
}
