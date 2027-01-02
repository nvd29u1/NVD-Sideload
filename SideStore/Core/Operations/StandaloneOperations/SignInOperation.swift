//
//  SignInOperation.swift
//  NVD Sideload
//
//  Created by Magesh K on 7/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

@preconcurrency import UIKit
import Foundation
import CoreData
import SideSign

struct SignInResult {
    let team: ALTTeam
    let certificate: ALTCertificate?
    let session: ALTAppleAPISession
    // NVD 1.2 build 1: tai khoan vua dang nhap co phai tai khoan mac dinh
    // khong (de AuthManager biet co cache vao slot mac dinh hay khong).
    let isDefaultAccount: Bool
}

final class SignInOperation: BaseStandaloneOperation<StandaloneOperationContext, SignInResult>, @unchecked Sendable {
    
    private var appleIDEmailAddress: String?
    private var requiresPostAuthFlow = false
    // NVD 1.2 build 1: quyet dinh o startAuthentication, sau khi biet
    // team/tai khoan tra ve (true = chua co tai khoan active nao, hoac
    // tai khoan nay von da la active).
    private var signedInAsDefault = false
    // Bat khi lan dang nhap truoc bi GrandSlam tu choi -20970 voi
    // Anisette tren may: lan thu lai lay Anisette Mac tu xa dung 1 lan.
    private var forceRemoteAnisetteOnce = false
    // -29004: Apple sang loc danh tinh Anisette, ti le duoc nhan
    // khoang 1/12 (iloader #1648). Thu lai toi da 12 danh tinh moi
    // bang Anisette Mac tu xa, dung lai mat khau da nhap (loi o buoc
    // init, truoc khi mat khau duoc kiem tra).
    private var lastCredentials: (String, String)?
    private var reuseCredentialsOnce = false
    
    let signInHandler: SignInHandler
    let anisetteServerHandler: AnisetteServerHandler
    let skipDeviceRegistration: Bool
    let skipCertificateProvisioning: Bool
    let skipResign: Bool
    let skipHowTos: Bool
    let certificateFlow: CertificateProvisioningFlow
    let deviceRegistrationFlow: DeviceRegistrationFlow

    init(
        context: StandaloneOperationContext,
        signInHandler: SignInHandler,
        anisetteServerHandler: AnisetteServerHandler,
        skipDeviceRegistration: Bool = false,
        skipCertificateProvisioning: Bool = false,
        skipResign: Bool = false,
        skipHowTos: Bool = false
    ) throws {
        self.signInHandler = signInHandler
        self.anisetteServerHandler = anisetteServerHandler
        self.skipDeviceRegistration = skipDeviceRegistration
        self.skipCertificateProvisioning = skipCertificateProvisioning
        self.skipResign = skipResign
        self.skipHowTos = skipHowTos
        self.certificateFlow = CertificateProvisioningFlow(
            handler: signInHandler,
            skipCertificateProvisioning: skipCertificateProvisioning
        )
        self.deviceRegistrationFlow = DeviceRegistrationFlow(handler: signInHandler)

        try super.init(context: context)
        self.debugLog("""
        [SignInOperation] Initialized with options:
          • skipDeviceRegistration: \(skipDeviceRegistration)
          • skipCertificateProvisioning: \(skipCertificateProvisioning)
          • skipResign: \(skipResign)
          • skipHowTos: \(skipHowTos)
        """)
    }

    // MARK: - NVD 1.1 build 4: lỗi lấy Anisette / cấp chứng chỉ máy (401)
    //
    // Anisette được lấy TRƯỚC khi mật khẩu Apple ID được gửi đi, nên mọi lỗi
    // từ getAnisetteData() đều không liên quan tới mật khẩu/tài khoản. Bọc
    // lại thành AnisetteProvisioningError để vòng lặp đăng nhập nhận diện
    // được và thoát thay vì hỏi lại mật khẩu vô hạn (P5), đồng thời báo lỗi
    // rõ bằng tiếng Việt cho người dùng.

    /// Lỗi lấy dữ liệu Anisette (cấp chứng chỉ máy ADI).
    struct AnisetteProvisioningError: LocalizedError {
        let underlyingError: Error

        var errorDescription: String? {
            // NVD 1.2 build 4: lỗi đã bọc rồi thì hiện thẳng, không
            // bọc chồng (tránh câu lồng nhau khi AnisetteProvider
            // ném lại lỗi đã bọc).
            if let provisioningError = underlyingError as? Self {
                return provisioningError.localizedDescription
            }
            // NVD 1.2 build 1: fetchRemote da doi loi "thu het may chu"
            // thanh OperationError tieng Viet day du — hien thang, khong
            // boc them cau mo dau chung.
            if let operationError = underlyingError as? OperationError,
               case .anisetteServerUnavailable = operationError {
                return operationError.localizedDescription
            }
            if Self.isProvisioning401(underlyingError) {
                return "Apple từ chối cấp chứng chỉ máy (lỗi 401). Lỗi này xảy ra trước khi mật khẩu được gửi đi nên mật khẩu không phải nguyên nhân. Hãy thử tắt mục On-Device Anisette trong Cài đặt để dùng máy chủ remote, hoặc đặt lại adi.pb rồi thử lại sau."
            }
            // NVD 1.1 build 5: máy chủ Anisette trả trang lỗi HTML (vd HTTP
            // 503) thì `AnisetteError.badServerResponse` nhúng nguyên trang
            // đó vào `localizedDescription` — rút gọn thành một câu ngắn,
            // không hiện HTML thô lên toast.
            if Self.isServerUnavailable(underlyingError) {
                return "Máy chủ Anisette tạm thời không khả dụng, thử lại sau."
            }
            // NVD 1.2 build 4: -45061 "Device not provisioned" —
            // máy chưa được cấp chứng chỉ ADI (hay gặp sau khi cài
            // mới qua iLoader, adi.pb cũ đã mất; xem upstream
            // upstream issue #1501). KHÁC -45063: khởi động lại
            // máy KHÔNG sửa được; cách sửa được cộng đồng xác nhận
            // là đặt lại adi.pb rồi đăng nhập lại, hoặc tắt mục
            // On-Device Anisette để dùng máy chủ remote.
            if Self.isADI45061(underlyingError) {
                return "Thiết bị chưa được cấp chứng chỉ máy (lỗi ADI -45061). Hãy đặt lại adi.pb trong Cài đặt → Tùy chỉnh người dùng rồi đăng nhập lại, hoặc tắt mục On-Device Anisette để dùng máy chủ remote."
            }
            // NVD 1.1 build 6: lỗi ADI local (vd -45063 "Pending ADI
            // session") — phiên cấp chứng chỉ máy kẹt ở daemon hệ
            // thống, tắt app không xoá được, chỉ khởi động lại máy
            // mới hết. Báo gọn bằng tiếng Việt, không hiện chuỗi
            // lỗi thô của AnisetteKit.
            if Self.isLocalADIError(underlyingError) {
                return "Không lấy được dữ liệu Anisette trên máy (phiên ADI đang kẹt, chỉ hết sau khi khởi động lại máy). Hãy khởi động lại máy rồi đăng nhập lại."
            }
            return "Không lấy được dữ liệu Anisette (\(underlyingError.localizedDescription)). Lỗi này xảy ra trước khi mật khẩu được gửi đi nên mật khẩu không phải nguyên nhân."
        }

        /// Nhận diện lỗi máy chủ ở bước cấp chứng chỉ máy: HTTP 5xx hoặc
        /// payload là trang lỗi HTML (vd `AnisetteError.badServerResponse`
        /// với statusCode 503 và payload HTML).
        static func isServerUnavailable(_ error: Error) -> Bool {
            if let anisetteError = error as? SideSign.AnisetteError,
               case .badServerResponse(let statusCode, let payload) = anisetteError {
                return statusCode >= 500 || AppleServerUnavailableError.payloadLooksLikeServerErrorPage(payload)
            }
            return AppleServerUnavailableError.payloadLooksLikeServerErrorPage(error.localizedDescription)
        }

        /// Nhận diện lỗi 401 ở bước cấp chứng chỉ máy (finish provisioning).
        /// Đường remote của SideSign bọc lỗi HTTP thành
        /// `.badServerResponse(statusCode: 401, ...)`; đường ODA thì lỗi phát
        /// ra từ AnisetteKit (dependency SPM remote, không có trong source
        /// local) nên chỉ nhận diện được qua nội dung, vd:
        /// "HTTP error (401): Apple PTM/TK endpoint returned HTTP 401".
        static func isProvisioning401(_ error: Error) -> Bool {
            if let anisetteError = error as? SideSign.AnisetteError,
               case .badServerResponse(let statusCode, _) = anisetteError {
                return statusCode == 401
            }
            let description = error.localizedDescription
            guard description.contains("401") else { return false }
            return description.contains("PTM") || description.contains("TK") || description.localizedLowercase.contains("provisioning")
        }

        /// Nhận diện riêng lỗi ADI -45061 "Device not provisioned":
        /// máy chưa được cấp chứng chỉ ADI (vd cài mới qua iLoader,
        /// adi.pb cũ đã mất) — khác -45063 ở cách sửa: khởi động
        /// lại máy không hết, phải đặt lại adi.pb hoặc dùng remote.
        static func isADI45061(_ error: Error) -> Bool {
            let description = error.localizedDescription
            if description.contains("-45061") { return true }
            if description.contains("Device not provisioned") { return true }
            return false
        }

        /// Nhận diện lỗi ADI local ở bước cấp chứng chỉ máy trên
        /// thiết bị (vd mã -45063 "Pending ADI session", mã -45061
        /// "Device not provisioned").
        /// Lỗi này phát ra từ AnisetteKit (dependency SPM remote,
        /// không có trong source local) và được SideSign ném lại
        /// nguyên dạng, không bọc thành `SideSign.AnisetteError` —
        /// nên chỉ nhận diện được qua nội dung
        /// `localizedDescription`, vd:
        /// "ADI native error (-45063): ADIProvisioningStart failed
        /// (Pending ADI session (-45063)): -45063".
        /// Chỉ khớp đúng dấu hiệu của lỗi ADI local (mã -45063 /
        /// mã -45061 / "ADI native error" / "Pending ADI session" /
        /// "Device not provisioned"), không khớp lỗi mạng/HTTP
        /// (401/503) để không bắt nhầm.
        static func isLocalADIError(_ error: Error) -> Bool {
            let description = error.localizedDescription
            if description.contains("-45063") { return true }
            if description.contains("-45061") { return true }
            if description.contains("ADI native error") { return true }
            if description.contains("Pending ADI session") { return true }
            if description.contains("Device not provisioned") { return true }
            return false
        }
    }

    // MARK: - NVD 1.1 build 5: máy chủ Apple trả trang lỗi (vd HTTP 503)
    //
    // `sendAuthenticationRequest` (SideSign, GsService2) không kiểm tra
    // HTTP status: trang HTML 503 làm `parsePlistOrJSON` thất bại rồi ném
    // `ServerError.invalidResponseFormat` nhúng nguyên trang HTML vào
    // `localizedDescription`, toast hiện cả trang lỗi. Bọc lại thành lỗi
    // này để chỉ hiện một câu tiếng Việt ngắn, không kèm payload.

    /// Lỗi máy chủ Apple trả dữ liệu không dùng được ở bước đăng nhập.
    struct AppleServerUnavailableError: LocalizedError {
        let underlyingError: Error

        var errorDescription: String? {
            if Self.isServerUnavailable(underlyingError) {
                return "Máy chủ Apple tạm thời không khả dụng, thử lại sau."
            }
            return "Máy chủ Apple trả về dữ liệu không hợp lệ, thử lại sau."
        }

        /// Bọc `SideSign.ServerError` ở bước đăng nhập khi máy chủ trả dữ
        /// liệu không phân tích được (không liên quan tới mật khẩu — sai
        /// mật khẩu đi đường mã lỗi trong response đã parse).
        /// NVD fix: KHÔNG bọc `.underlyingError` — nó mang mã lỗi thật
        /// của Apple (vd -22410, -80046); bọc lại sẽ che mất mã thật và
        /// làm các nhánh `SignInFailure.classify` thành mã chết.
        /// Trả nil với lỗi khác (gồm `.underlyingError`) để vòng lặp
        /// xử lý tiếp như cũ.
        static func from(_ error: Error) -> AppleServerUnavailableError? {
            guard let serverError = error as? SideSign.ServerError else { return nil }
            switch serverError {
            case .invalidResponseFormat, .badServerResponse, .missingKey:
                return AppleServerUnavailableError(underlyingError: error)
            case .underlyingError:
                return nil
            }
        }

        /// Chỉ coi là lỗi máy chủ tạm thời khi payload có dấu hiệu trang
        /// lỗi HTML hoặc lỗi 5xx. Hai chỗ khác cũng ném
        /// `.invalidResponseFormat` (SPD đã giải mã, token đã giải mã) không
        /// phải HTML HTTP nên không được map bừa thành lỗi 503 — các trường
        /// hợp đó rơi vào câu ngắn chung ở `errorDescription`.
        static func isServerUnavailable(_ error: Error) -> Bool {
            guard let serverError = error as? SideSign.ServerError else { return false }
            let payload: String
            switch serverError {
            case .invalidResponseFormat(let rawPayload):
                payload = rawPayload
            case .badServerResponse(_, let jsonPayload):
                payload = jsonPayload
            case .missingKey(_, let jsonPayload):
                payload = jsonPayload
            case .underlyingError:
                return false
            }
            return payloadLooksLikeServerErrorPage(payload)
        }

        static func payloadLooksLikeServerErrorPage(_ payload: String) -> Bool {
            let lowered = payload.lowercased()
            if lowered.contains("<html") || lowered.contains("<!doctype") { return true }
            if lowered.contains("service temporarily unavailable") { return true }
            // NVD fix: không nhận số trần ("500"/"503"...) — chuỗi số hay
            // base64 bất kỳ cũng khớp nhầm. Chỉ nhận mã 5xx khi đứng sau
            // "http" (vd "HTTP 503", "HTTP error (503)").
            return Self.matchesHTTP5xx(in: lowered)
        }

        /// Mã 5xx chỉ tính khi đứng sau "http", không phân biệt hoa/thường.
        static func matchesHTTP5xx(in text: String) -> Bool {
            guard let regex = try? NSRegularExpression(pattern: #"http[^0-9]{0,10}(500|502|503|504)\b"#, options: .caseInsensitive) else { return false }
            let range = NSRange(location: 0, length: text.utf16.count)
            return regex.firstMatch(in: text, options: [], range: range) != nil
        }
    }

    private func getAnisetteData() async throws -> ALTAnisetteData {
        if forceRemoteAnisetteOnce {
            forceRemoteAnisetteOnce = false
            debugLog("[SignInOperation] -20970 retry: fetching remote Mac Anisette once...")
            return try await AnisetteProvider.fetchRemote(handler: self.anisetteServerHandler, odaAlreadyAttempted: true)
        }
        do {
            return try await AnisetteProvider.fetch(handler: self.anisetteServerHandler)
        } catch {
            // NVD 1.2 build 4: fetch() đã fallback sang remote khi
            // gặp lỗi ADI local và bọc lỗi thành
            // AnisetteProvisioningError nếu remote cũng thất bại —
            // ném lại nguyên, không thử remote lần nữa, không xoá
            // adi.pb (giữ nguyên ngữ nghĩa build 6).
            if error is AnisetteProvisioningError {
                throw error
            }

            // NVD 1.1 build 6 — Lỗi ADI local -45063 ("Pending ADI
            // session"): phiên cấp chứng chỉ máy kẹt ở daemon hệ
            // thống (tắt app không xoá được, chỉ khởi động lại máy
            // mới hết), xảy ra TRƯỚC khi gọi mạng nên nhánh
            // fallback-401 của build 4 không bao giờ chạm tới nó
            // (nhánh đó chỉ bắt lỗi có mã 401). Thử lại on-device
            // trong cùng phiên boot sẽ lỗi y hệt nên KHÔNG thử lại
            // on-device nữa (cũng không xoá adi.pb — blob có thể
            // vẫn dùng được sau khi khởi động lại máy) mà fallback
            // ngay sang máy chủ Anisette remote đúng 1 lần cho lần
            // đăng nhập này. Không đổi mặc định ODA, không đổi
            // server mặc định. Nếu remote cũng thất bại thì lỗi
            // remote được báo gọn, thoát vòng lặp (P5).
            // Nhánh này còn là lưới an toàn thứ hai: từ build 4,
            // AnisetteProvider.fetch() đã fallback ngay từ đầu nên
            // lỗi ADI local thô hiếm khi tới được đây nữa.
            // Lưu ý thẳng: theo LiveContainer issue #1750, remote
            // cũng có thể 401 y hệt nếu gốc là Apple chặn
            // provisioning giả lập — khi đó cách sửa thật nằm ở
            // AnisetteKit/upstream, không nằm trong fork.
            if AnisetteProvisioningError.isLocalADIError(error),
               UserDefaults.standard.useOnDeviceAnisette {
                debugLog("[SignInOperation] getAnisetteData failed with local ADI error (-45063 / Pending ADI session). Skipping on-device retry (session stays stuck until reboot) and falling back to remote Anisette server once for this attempt...")
                do {
                    return try await AnisetteProvider.fetchRemote(handler: self.anisetteServerHandler, odaAlreadyAttempted: true)
                } catch {
                    throw AnisetteProvisioningError(underlyingError: error)
                }
            }

            guard AnisetteProvisioningError.isProvisioning401(error) else {
                throw AnisetteProvisioningError(underlyingError: error)
            }

            // P1 — Thử lại đúng 1 lần sau khi xoá adi.pb: blob cũ có thể
            // hỏng/kẹt (lỗi ADI -45063 "Pending ADI session" trước đó cũng
            // thuộc đường này). Chỉ 1 lần để tránh vòng lặp provisioning
            // liên tục với Apple. Lưu ý thẳng: theo LiveContainer issue
            // #1750, reset adi.pb KHÔNG sửa được lỗi 401 này nếu gốc là
            // Apple chặn provisioning giả lập — khi đó cách sửa thật nằm ở
            // AnisetteKit/upstream, không nằm trong fork.
            debugLog("[SignInOperation] getAnisetteData failed with provisioning 401. Clearing adi.pb and retrying once...")
            AnisetteConfigManager.shared.anisetteAdiBlob = nil
            SideSign.AnisetteDataManager.shared.clearCache()
            do {
                return try await AnisetteProvider.fetch(handler: self.anisetteServerHandler)
            } catch {
                guard AnisetteProvisioningError.isProvisioning401(error) else {
                    throw AnisetteProvisioningError(underlyingError: error)
                }

                // P2 — Fallback sang máy chủ Anisette remote mặc định
                // (mac-ani.jkcoxson.com) đúng 1 lần cho lần thử này. Không đổi
                // UserDefaults.useOnDeviceAnisette, không đổi server mặc
                // định. Cũng theo issue #1750, remote cũng có thể 401 y hệt
                // nếu gốc là Apple chặn — khi đó lỗi được báo rõ (P5).
                guard UserDefaults.standard.useOnDeviceAnisette else {
                    throw AnisetteProvisioningError(underlyingError: error)
                }
                debugLog("[SignInOperation] On-device Anisette still returns provisioning 401. Falling back to remote Anisette server once for this attempt...")
                do {
                    return try await AnisetteProvider.fetchRemote(handler: self.anisetteServerHandler, odaAlreadyAttempted: true)
                } catch {
                    throw AnisetteProvisioningError(underlyingError: error)
                }
            }
        }
    }
    
    // Main Pipeline Execution
    override func execute(parentProgress: Progress?) async throws -> SignInResult {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[SignInOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[SignInOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)

        do {
            var authResult: SignInResult?
            var identityAttempt = 0
            // -20970 chu yeu do serial/khai bao app, doi danh tinh nhieu
            // lan khong giup ma de bi Apple gioi han: chi thu lai 1 lan.
            var rejectedAttempt = 0
            while true {
                do {
                    authResult = try await self.startAuthentication { [weak self] progress in
                        self?.setProgress(progress)
                    }
                    break
                } catch where (Self.isGrandSlamIdentityRejected(error)
                    || Self.isDeviceIDMismatch(error)
                    || Self.isEnvironmentMismatch(error))
                    && identityAttempt < 11
                    && (!Self.isGrandSlamIdentityRejected(error) || rejectedAttempt < 1)
                    && !self.isCancelled {
                    // -20970/-22410/-29004 deu o buoc init, truoc khi
                    // mat khau duoc kiem tra: danh tinh Anisette bi
                    // Apple tu choi/sang loc (ti le nhan khoang 1/12,
                    // iloader #1648). Xoa ca adi.pb lan identifier
                    // (chi xoa adi.pb thi danh tinh cu van bi tu choi),
                    // bo qua deviceID tuy chinh cu, cap danh tinh moi
                    // bang Anisette Mac tu xa, dung lai mat khau da
                    // nhap. Khong doi mac dinh Anisette tren may.
                    identityAttempt += 1
                    if Self.isGrandSlamIdentityRejected(error) { rejectedAttempt += 1 }
                    self.debugLog("[SignInOperation] GrandSlam identity rejected. Fresh identity retry \(identityAttempt)/11 with remote Mac Anisette...")
                    await self.signInHandler.signInStatus("Apple chưa nhận danh tính máy. Đang thử danh tính mới (lần \(identityAttempt + 1)/12)…")
                    AnisetteConfigManager.shared.anisetteAdiBlob = nil
                    AnisetteConfigManager.shared.anisetteIdentifier = nil
                    SideSign.AnisetteDataManager.shared.clearCache()
                    await AnisetteConfigManager.shared.setIgnoreStaleCustomIdentity(true)
                    self.forceRemoteAnisetteOnce = true
                    self.reuseCredentialsOnce = self.lastCredentials != nil
                }
            }
            await AnisetteConfigManager.shared.setIgnoreStaleCustomIdentity(false)
            guard let authResult else { throw OperationError.unknownResult }
            
            try await self.finalizeAuthentication(result: .success(authResult))
            self.setProgress(100)
            return authResult
        } catch {
            self.debugLog("[SignInOperation] execute caught error during authentication: \(error). Cleaning up...")
            await AnisetteConfigManager.shared.setIgnoreStaleCustomIdentity(false)
            if !AuthManager.shared.hasStoredPassword &&
               !AuthManager.shared.hasStoredXcodeToken
            {
                await AuthManager.shared.signOut()
            }
            try? await self.finalizeAuthentication(result: .failure(error))
            throw error
        }
    }
    
    /// Nhan dien loi GrandSlam -20970 (ke ca loi boc ben trong):
    /// Apple tu choi yeu cau xac thuc dau tien, truoc khi kiem tra
    /// mat khau, nen khong phai loi tai khoan/mat khau.
    static func isGrandSlamIdentityRejected(_ error: Error) -> Bool {
        var current: Error? = error
        var depth = 0
        while let e = current, depth < 5 {
            if let serverError = e as? SideSign.ServerError,
               case .underlyingError(let code, _) = serverError, code == -20970 {
                return true
            }
            if (e as NSError).code == -20970 { return true }
            if let wrapped = e as? ALTWrappedError {
                current = wrapped.wrappedError
            } else {
                current = (e as NSError).userInfo[NSUnderlyingErrorKey] as? Error
            }
            depth += 1
        }
        return error.localizedDescription.contains("(-20970)")
    }

    /// NVD 1.2 build 25: nhan dien loi Apple -29004 (ke ca loi boc ben trong).
    static func isEnvironmentMismatch(_ error: Error) -> Bool {
        var current: Error? = error
        var depth = 0
        while let e = current, depth < 5 {
            if let serverError = e as? SideSign.ServerError,
               case .underlyingError(let code, _) = serverError, code == -29004 {
                return true
            }
            if (e as NSError).code == -29004 { return true }
            if let wrapped = e as? ALTWrappedError {
                current = wrapped.wrappedError
            } else {
                current = (e as NSError).userInfo[NSUnderlyingErrorKey] as? Error
            }
            depth += 1
        }
        return error.localizedDescription.contains("(-29004)")
    }

    /// Nhan dien loi GrandSlam -22410 (ke ca loi boc ben trong):
    /// X-Mme-Device-Id lech danh tinh Anisette da cap.
    static func isDeviceIDMismatch(_ error: Error) -> Bool {
        var current: Error? = error
        var depth = 0
        while let e = current, depth < 5 {
            if let serverError = e as? SideSign.ServerError,
               case .underlyingError(let code, _) = serverError, code == -22410 {
                return true
            }
            if (e as NSError).code == -22410 { return true }
            if let wrapped = e as? ALTWrappedError {
                current = wrapped.wrappedError
            } else {
                current = (e as NSError).userInfo[NSUnderlyingErrorKey] as? Error
            }
            depth += 1
        }
        return error.localizedDescription.contains("(-22410)")
    }

    private func startAuthentication(reportProgress: @escaping @Sendable (Int64) -> Void) async throws -> SignInResult {
        let (account, session) = try await self.authenticationLoop()

        let stepWeight: Int64 = self.skipDeviceRegistration ? 33 : 25
        reportProgress(stepWeight)

        if self.isCancelled { throw OperationError.cancelled }

        // Resolve Team & Save State
        let team = try await self.fetchTeam(for: account, session: session)
        // NVD 1.2 build 1: chi dat lam mac dinh khi chua co tai khoan
        // active nao, hoac tai khoan nay von da la active. Tai khoan thu
        // 2 tro di giu nguyen tai khoan mac dinh cu (khong xoa tai khoan
        // cu nhu ban cu — saveTeamAndAccount(makeActive:) chi lat co khi
        // makeActive == true).
        self.signedInAsDefault = await self.shouldMakeDefault(accountIdentifier: team.account?.identifier ?? account.identifier)
        try await self.saveTeamAndAccount(team, makeActive: self.signedInAsDefault)
        self.certificateFlow.teamIsDefault = self.signedInAsDefault
        if self.signedInAsDefault {
            AuthManager.shared.mirrorCredentialsToGlobal(forAccountID: account.identifier)
        } else {
            AuthManager.shared.cacheAuthenticatedSession(session, team: team, forAccountID: account.identifier)
        }
        reportProgress(stepWeight * 2)

        let authResult = try await self.provision(
            team: team,
            session: session,
            stepWeight: stepWeight,
            reportProgress: reportProgress
        )
        
        return authResult
    }

    private func authenticationLoop() async throws -> (account: ALTAccount, session: ALTAppleAPISession) {
        self.verboseLog("[SignInOperation] authenticationLoop: Requesting credentials...")
        let handler = self.signInHandler
        
        while true {
            let (appleID, password): (String, String)
            if self.reuseCredentialsOnce, let cached = self.lastCredentials {
                self.reuseCredentialsOnce = false
                (appleID, password) = cached
            } else {
                (appleID, password) = try await handler.credentials()
                self.lastCredentials = (appleID, password)
            }
            if self.isCancelled { throw OperationError.cancelled }
            
            do {
                let (account, session) = try await self.signIn(appleID: appleID, password: password)
                self.debugLog("[SignInOperation] authenticationLoop: signIn succeeded.")
                
                await handler.handleSignInResult(.success((account, session)))
                
                self.requiresPostAuthFlow = true
                return (account, session)
            } catch {
                self.debugLog("[SignInOperation] authenticationLoop: Attempt failed with error: \(error)")
                if error is AnisetteProvisioningError {
                    // P5: lỗi Anisette xảy ra TRƯỚC khi mật khẩu được gửi đi
                    // nên hỏi lại mật khẩu là vô ích — thoát vòng lặp và để
                    // lỗi tiếng Việt hiện rõ cho người dùng thay vì hỏi lại
                    // mật khẩu vô hạn. (Lỗi mật khẩu/tài khoản thật vẫn đi
                    // nhánh dưới và hỏi lại như cũ.)
                    throw error
                }
                if let serverUnavailableError = AppleServerUnavailableError.from(error) {
                    // NVD 1.1 build 5: máy chủ Apple trả trang lỗi (vd HTTP
                    // 503) thì hỏi lại mật khẩu cũng vô ích — thoát vòng lặp
                    // và báo một câu tiếng Việt ngắn, không hiện HTML thô.
                    // Không tự thử lại, để người dùng bấm Đăng nhập lại tay.
                    throw serverUnavailableError
                }
                if let classification = SignInFailure.classify(error) {
                    switch classification {
                    case .identityRejected, .identityMismatch, .rateLimited:
                        // NVD 1.2 build 1: lỗi danh tính máy (-80046/-80045)
                        // hoặc giới hạn đăng nhập (-22411) — hỏi lại mật khẩu
                        // vô ích, thoát vòng lặp (P5) và báo lỗi tiếng Việt
                        // đã chuẩn hoá thay vì hỏi lại mật khẩu vô hạn.
                        throw SignInFailure.normalized(error)
                    case .serverUnavailable, .endpointUnavailable:
                        break
                    }
                }
                // NVD fix: mã lỗi thật của Apple không có nhánh riêng
                // (vd -22410, -29003) — không liên quan mật khẩu nên
                // không hỏi lại, ném thẳng lỗi gốc ra: errorDescription
                // của nó đã có dạng "<message> (<code>)". Lỗi gốc đầy
                // đủ đã được debugLog ở đầu nhánh catch. Bóc
                // ALTWrappedError như SignInFailure.classify để không
                // bỏ sót lỗi bị bọc.
                let unwrappedError: Error
                if let wrapped = error as? ALTWrappedError {
                    unwrappedError = wrapped.wrappedError
                } else {
                    unwrappedError = error
                }
                if let serverError = unwrappedError as? SideSign.ServerError,
                   case .underlyingError = serverError {
                    throw unwrappedError
                }
                await handler.handleSignInResult(.failure(error))
            }
        }
    }
    
    private func signIn(appleID: String, password: String) async throws -> (ALTAccount, ALTAppleAPISession) {
        self.appleIDEmailAddress = appleID

        var anisetteData = try await self.getAnisetteData()
        let handler = self.signInHandler

        let xcodeVersion = await AnisetteConfigManager.shared.resolvedXcodeVersion()

        // NVD 1.2 build 1 (SuperStore §1.5, gioi han theo bao cao §5.1):
        // thu lai dang nhap Apple toi da 3 lan, CHI khi loi thuoc dang tam
        // thoi phia may chu (SignInFailure.shouldRetryOnAnotherServer).
        // Loi danh tinh (-80046/-80045) va gioi han (-22411) khong thu lai
        // ma nem ra de authenticationLoop thoat (P5). Moi lan thu lai chi
        // lay Anisette tu may chu thanh cong gan nhat, khong quet lai ca
        // danh sach (giu ngan sach 2 luot quet moi lan dang nhap); lay
        // lai that bai thi dung tiep du lieu Anisette cu.
        var lastError: Error?
        for attempt in 1...3 {
            if attempt > 1 {
                if self.isCancelled { throw OperationError.cancelled }
                SideSign.AnisetteDataManager.shared.clearCache()
                try await Task.sleep(nanoseconds: UInt64((attempt - 1) * 2) * 1_000_000_000)
                await handler.signInStatus("Apple chưa phản hồi. Đang thử lại (lần \(attempt)/3)…")
                if let lastServer = URL(string: UserDefaults.standard.menuAnisetteURL) {
                    if let freshData = try? await AnisetteProvider.fetchFromServer(lastServer, handler: self.anisetteServerHandler) {
                        anisetteData = freshData
                    } else if let freshData = try? await AnisetteProvider.fetchRemote(handler: self.anisetteServerHandler, odaAlreadyAttempted: true) {
                        // Hoc BariStore: may chu cu chet thi lay cung
                        // danh tinh qua may chu du phong khac, khong
                        // dung lai du lieu Anisette cu da het han.
                        debugLog("[SignInOperation] Last Anisette server failed; fetched same identity via fallback servers.")
                        anisetteData = freshData
                    } else {
                        debugLog("[SignInOperation] Re-fetching Anisette from last successful server failed. Reusing previous Anisette data for retry...")
                    }
                }
            }

            // NVD 1.2 build 2 (port lekhanh9): dong bo GrandSlam
            // User-Agent theo Anisette userAgent khi khong co
            // sidesign-config.json (tuc nguoi dung khong ghi de
            // header tay). Chay moi lan thu dang nhap vi
            // anisetteData co the duoc lay lai o lan thu 2-3; khong
            // cham vong thu lai 3 lan cua build 1.
            // NVD 1.2 build 6: KHONG doi sang
            // Constants.GrandSlam.userAgent nhu lekhanh9 59f880e2 —
            // fix "Mac OS X;" cua build 7 nam o header Anisette
            // clientInfo, khong phai GrandSlam UA; luong dang nhap
            // hien tai (dong bo theo anisetteData.userAgent) da
            // kiem chung that ngay 5/12 (tao duoc cert), doi UA
            // them rui ro hong dang nhap ma khong co loi ich chung
            // minh cho NVD.
            if !SideSignConfigManager.shared.hasConfigFile() && !anisetteData.userAgent.isEmpty {
                DeveloperPortal.shared.customHeaders.grandSlam.userAgent = anisetteData.userAgent
            }

            // -22410: Apple so X-Mme-Device-Id nguyen van voi danh
            // tinh da cap, lech hoa/thuong cung bi tu choi. Danh tinh
            // cap bang UUID Swift (chu hoa) va header yeu cau cung chu
            // hoa, nen chuan hoa deviceID ve chu hoa truoc khi gui.
            if !anisetteData.deviceID.isEmpty {
                anisetteData.deviceID = anisetteData.deviceID.uppercased()
            }

            do {
                let (account, session) = try await AuthManager.shared.signIn(
                    appleID: appleID,
                    password: password,
                    anisetteData: anisetteData,
                    xcodeVersion: xcodeVersion,
                    accountRepairHandler: { url, message in
                        await handler.accountRepair(url: url, message: message)
                    },
                    verificationHandler: { request in
                        try await handler.verificationCode(for: request)
                    }
                )

                // NVD 1.2 build 1: luu thong tin dang nhap vao khoang
                // rieng cua tai khoan vua dang nhap (`account.<id>.*`),
                // giu nguyen cert rieng da co (neu co). Slot global chi
                // duoc dong bo khi tai khoan nay la mac dinh —
                // startAuthentication lam sau khi biet team
                // (mirrorCredentialsToGlobal).
                // NVD 1.2 build 6 (port lekhanh9 persistSession):
                // luu them 5 token GrandSlam (idms/pet/sk/c/han) vao
                // khoang rieng de tu gia han phien khong can 2FA.
                // Khong goi persistSession global o day — slot
                // global chi dong bo khi tai khoan la mac dinh.
                var credentials = Keychain.shared.credentials(forAccount: account.identifier) ?? Keychain.AccountCredentials()
                credentials.email = appleID
                credentials.password = password
                credentials.adsid = session.dsid
                credentials.xcodeToken = session.authToken
                credentials.idmsToken = session.idmsToken
                credentials.petToken = session.petToken
                credentials.sessionKey = session.sessionKey
                credentials.tokenCookie = session.tokenCookie
                credentials.tokenExpirationDate = session.expirationDate.map { ISO8601DateFormatter().string(from: $0) }
                Keychain.shared.setCredentials(credentials, forAccount: account.identifier)

                return (account, session)
            } catch {
                lastError = error
                guard SignInFailure.shouldRetryOnAnotherServer(error), attempt < 3, !self.isCancelled else {
                    throw error
                }
                debugLog("[SignInOperation] Apple sign-in attempt \(attempt) failed with retryable error. Retrying...")
            }
        }

        throw lastError ?? OperationError.unknownResult
    }

    /// True khi tai khoan nay duoc dat lam mac dinh: chua co tai khoan
    /// active nao trong DB, hoac chinh tai khoan nay von da active.
    private func shouldMakeDefault(accountIdentifier: String) async -> Bool {
        await DatabaseManager.shared.persistentContainer.performBackgroundTask { context in
            if DatabaseManager.shared.activeAccount(in: context) == nil {
                return true
            }
            let request = Account.fetchRequest() as NSFetchRequest<Account>
            request.predicate = NSPredicate(format: "%K == %@", #keyPath(Account.identifier), accountIdentifier)
            return (try? context.fetch(request).first?.isActiveAccount) ?? false
        }
    }


    private func provision(team: ALTTeam,
                           session: ALTAppleAPISession,
                           stepWeight: Int64,
                           reportProgress: @escaping @Sendable (Int64) -> Void) async throws -> SignInResult
    {
        if self.isCancelled { throw OperationError.cancelled }

        // 1. Resolve Certificate (Custom vs Developer Portal)
        self.verboseLog("[SignInOperation] Resolving signing certificate...")
        let resolvedCertificate: ALTCertificate?
        if let certificate = try await self.certificateFlow.resolveCertificate(for: team) {
            self.debugLog("[SignInOperation] Resolved signing certificate (serial: \(certificate.serialNumber)).")
            resolvedCertificate = certificate
        } else {
            self.debugLog("[SignInOperation] Certificate resolution skipped by user.")
            await self.signInHandler.showCertificateSkipAcknowledgment()
            resolvedCertificate = nil
        }

        // 2. Register Current Device
        if !self.skipDeviceRegistration {
            self.verboseLog("[SignInOperation] Registering current device...")
            if let device = try await self.deviceRegistrationFlow.registerCurrentDevice(for: team) {
                self.debugLog("[SignInOperation] Registered current device UDID: \(device.identifier).")
                reportProgress(stepWeight * 3)
            } else {
                self.debugLog("[SignInOperation] Device registration skipped by user.")
                await self.signInHandler.showDeviceRegistrationSkipAcknowledgment()
            }
        }

        return SignInResult(
            team: team,
            certificate: resolvedCertificate,
            session: session,
            isDefaultAccount: self.signedInAsDefault
        )
    }
    
    private func finalizeAuthentication(result: Result<SignInResult, Error>) async throws {
        self.verboseLog("[SignInOperation] finalizeAuthentication: Starting cleanup...")
        
        switch result {
            case .failure(let error):
                self.debugLog("[SignInOperation] finalizeAuthentication: Failure result - \(error.localizedDescription)")
                await self.signInHandler.complete()
                self.verboseLog("[SignInOperation] finalizeAuthentication: invoked auth complete for .failure case...")
                
            case .success(let result):
                let team = result.team
                let certificate = result.certificate
                let session = result.session

                self.verboseLog("[SignInOperation] finalizeAuthentication: Authentication Success for team \(team.identifier) account.")
                
                var didResign = false
                if !self.skipResign,
                   let signingCertificate = certificate,
                   !self.skipCertificateProvisioning,
                   UserDefaults.standard.isDeviceRegistered
                {
                    let resignFlow = CodeSignValidationFlow(handler: self.signInHandler)
                    didResign = try await resignFlow.validateAndResignIfNeeded(
                        team: team,
                        certificate: signingCertificate,
                        portalCertificates: self.certificateFlow.portalCertificates,
                        context: self.context
                    )
                    self.verboseLog("[SignInOperation] finalizeAuthentication: didResign = \(didResign)")
                }
                
                if !self.skipHowTos && !didResign && self.requiresPostAuthFlow {
                    await self.signInHandler.resolvePostAuth()
                    self.verboseLog("[SignInOperation] finalizeAuthentication: post auth flow completed...")
                }
                
                await self.signInHandler.complete()
                self.verboseLog("[SignInOperation] finalizeAuthentication: invoked auth complete for .success case...")
        }
    }
}

// Persistence Helpers
private extension SignInOperation {

    private func saveTeamAndAccount(_ altTeam: ALTTeam, makeActive: Bool = false) async throws {
        let context = self.context.dbBackgroundContext
        try await context.perform {
            let account: Account
            let team: Team
            
            let accountIdentifier = altTeam.account?.identifier ?? altTeam.identifier
            if let tempAccount = Account.first(satisfying: NSPredicate(format: "%K == %@", #keyPath(Account.identifier), accountIdentifier), in: context) {
                account = tempAccount
            } else if let altAccount = altTeam.account {
                account = Account(altAccount, context: context)
            } else {
                let altAccount = ALTAccount(appleID: self.appleIDEmailAddress ?? "", identifier: accountIdentifier)
                account = Account(altAccount, context: context)
            }
            
            if let tempTeam = Team.first(satisfying: NSPredicate(format: "%K == %@", #keyPath(Team.identifier), altTeam.identifier), in: context) {
                team = tempTeam
            } else {
                team = Team(altTeam, account: account, context: context)
            }
            
            if let altAccount = altTeam.account {
                account.update(account: altAccount)
            }

            if let providedEmailAddress = self.appleIDEmailAddress {
                account.appleID = providedEmailAddress
            }
            
            team.update(team: altTeam)
            
            if makeActive {
                // Account
                account.isActiveAccount = true
                let otherAccountsFetchRequest = Account.fetchRequest() as NSFetchRequest<Account>
                otherAccountsFetchRequest.predicate = NSPredicate(format: "%K != %@", #keyPath(Account.identifier), account.identifier)
                let otherAccounts = try context.fetch(otherAccountsFetchRequest)
                for otherAccount in otherAccounts {
                    otherAccount.isActiveAccount = false
                }

                // Team
                team.isActiveTeam = true
                let otherTeamsFetchRequest = Team.fetchRequest() as NSFetchRequest<Team>
                otherTeamsFetchRequest.predicate = NSPredicate(format: "%K != %@", #keyPath(Team.identifier), team.identifier)
                let otherTeams = try context.fetch(otherTeamsFetchRequest)
                for otherTeam in otherTeams {
                    otherTeam.isActiveTeam = false
                }

                let isSparseRestorePatched   = ProcessInfo().sparseRestorePatched
                let isAppLimitDisabled       = UserDefaults.standard.isAppLimitDisabled

                UserDefaults.standard.activeAppsLimit = nil
                if team.type == .free {
                    if !isAppLimitDisabled && isSparseRestorePatched ||
                        isAppLimitDisabled && !isSparseRestorePatched 
                    {
                        UserDefaults.standard.activeAppsLimit = InstalledApp.freeAccountActiveAppsLimit
                    }
                }
            }
            
            try context.save()
        }
    }



    private func fetchTeam(for account: ALTAccount, session: ALTAppleAPISession) async throws -> ALTTeam {
        self.verboseLog("[SignInOperation] fetchTeam: Requesting teams from Apple...")
        let teams = try await DeveloperPortalProxy.shared.fetchTeams(for: account)
        
        guard !teams.isEmpty else {
            throw DeveloperPortalError.noTeams
        }
        
        // Tinh truoc vi targetID/matching deu khong phai Optional nen
        // khong dung duoc `if let` trong dieu kien.
        let targetID = self.context.accountID ?? account.identifier
        let matching = teams.filter({ $0.account?.identifier == targetID })

        let selectedTeam: ALTTeam
        if teams.count == 1 {
            selectedTeam = teams[0]
        } else if matching.count == 1 {
            // NVD 1.2 build 1: dang nhap cho mot tai khoan cu the (hoac
            // dang nhap lai) thi uu tien team cua chinh tai khoan do thay
            // vi hoi chon team; mo ho chi khi co nhieu team khop.
            self.debugLog("[SignInOperation] Multiple teams found (\(teams.count)). Using the team of the signing account (\(targetID)).")
            selectedTeam = matching[0]
        } else {
            self.debugLog("[SignInOperation] Multiple teams found (\(teams.count)). Prompting user for team selection...")
            selectedTeam = try await self.signInHandler.resolveTeam(teams)
        }
        
        self.debugLog("[SignInOperation] fetchTeam completed successfully ('\(selectedTeam.name)').")
        return selectedTeam
    }
}
