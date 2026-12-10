
//
//  RefreshVPNController.swift
//  NVD Sideload
//
//  NVD 1.2 build 1: "chi bat VPN khi gia han" (co che port tu
//  BigBahar/silo-store, pham vi 1 — gia han thu cong/foreground).
//  Bat LocalDevVPN qua URL scheme truoc khi gia han roi tat ngay sau
//  do; chi tat VPN do chinh controller nay bat len (co so huu
//  nvdVPNEnabledByRefresh). Mac dinh TAT (nvdVPNOnlyDuringRefresh).
//  NVD fix: bo gia han nen / lich 23:00 — co che nay chi dung cho gia
//  han tay/foreground (mo duoc app khac). Khong cham ensureMinimuxerReady,
//  fallback 10.7.0.1, EMProxy/WireGuard hay CellularRefreshManager.
//

import Foundation
import UIKit
import Minimuxer // NVD Sideload 1.0 build 13: kiem tra utun da bat san truoc khi mo URL enable.

final class RefreshVPNController {
    static let shared = RefreshVPNController()

    // URL scheme LocalDevVPN (da co trong LSApplicationQueriesSchemes;
    // nvdsideload da dang ky lam scheme goi lai — khong them scheme moi).
    // NVD Sideload 1.0 build 5: static de action Phim tat "Bat VPN" /
    // "Tat VPN" (EnableVPNIntent / DisableVPNIntent) dung chung URL.
    static let vpnEnableURL = URL(string: "localdevvpn://enable?scheme=nvdsideload")!
    static let vpnDisableURL = URL(string: "localdevvpn://disable?scheme=nvdsideload")!
    static let vpnSchemeURL = URL(string: "localdevvpn://")!

    private let lock = NSLock()
    private var _isBusy = false

    private var isBusy: Bool {
        get { lock.withLock { _isBusy } }
        set { lock.withLock { _isBusy = newValue } }
    }

    // Co so huu: chi tat VPN khi chinh wrapper nay da bat no.
    private var vpnEnabledByRefresh: Bool {
        get { UserDefaults.standard.nvdVPNEnabledByRefresh }
        set { UserDefaults.standard.nvdVPNEnabledByRefresh = newValue }
    }

    // NVD Sideload 1.0 build 11: dem so huu VPN — nhieu luot (cai dat,
    // gia han, kiem tra het han) co the can VPN cung luc. Chi tat VPN
    // khi luot so huu CUOI CUNG nha (dem ve 0); truoc day dung chung 1
    // co vpnEnabledByRefresh nen luot nao xong truoc cung tat mat VPN
    // cua luot kia, cai dat chet giua chung roi bam lai thi bat len —
    // cu bat tat lien tuc. Dem chi song trong bo nho; co UserDefaults
    // vpnEnabledByRefresh giu nguyen lam dau khoi dong lai (app chet
    // giua chung thi tat VPN luc mo lai — cleanupVPNOnLaunchIfNeeded).
    private var _vpnOwnerCount = 0

    private init() {}

    /// NVD 1.2 build 14: tren 4G/5G/LTE (khong Wi-Fi, gia han qua 4G bat)
    /// lockdownd/RP qua LocalDevVPN chi tra loi SAU KHI tat du lieu di dong
    /// (CellularRefreshManager.turnOffDataIfNeeded, chay ngay truoc buoc
    /// cai profile/app). Truoc day acquireVPN doi isMinimuxerReady 30 giay
    /// TRUOC buoc do nen luon bao "LocalDevVPN không kết nối được" tren 4G.
    /// O che do di dong chi can tunnel utun 10.7.x da len la du.
    private func isTunnelReadyForCurrentNetwork() async -> Bool {
        if CellularRefreshManager.shared.isCellularMode {
            let up = Minimuxer.shared.network.activeInterfaces.contains {
                $0.name.lowercased().hasPrefix("utun") && $0.ip.hasPrefix("10.7.")
            }
            if up { debugLog("[VPN] Đang dùng 4G/LTE: tunnel 10.7.x đã lên — để bước tắt dữ liệu di động lo phần kết nối máy") }
            return up
        }
        if case .success(true) = await isMinimuxerReady() { return true }
        return false
    }

    /// Giu 1 luot so huu VPN cho luot lam viec hien tai: neu chua co ai
    /// giu thi bat VPN len (mo URL scheme + doi tunnel san sang toi da
    /// 30 giay); neu da co luot khac giu thi chi doi tunnel san sang,
    /// khong mo enable lan 2. Thanh cong thi ben goi dang giu 1 luot va
    /// PHAI goi releaseVPN() sau khi xong. Nem loi ro rang khi khong mo
    /// duoc LocalDevVPN hoac tunnel khong len.
    /// NVD Sideload 1.0 build 13: `owner` la ten tac vu giu VPN (cai
    /// dat / gia han / kiem tra het han / gia han 23:00) — ghi vao log
    /// de lan loi sau biet ai bat/tat VPN luc nao.
    private func acquireVPN(owner: String = "không rõ") async throws {
        var firstOwner = false
        lock.withLock {
            if _vpnOwnerCount > 0 {
                _vpnOwnerCount += 1
            } else {
                _vpnOwnerCount = 1
                firstOwner = true
            }
        }

        guard firstOwner else {
            // Luot khac dang giu VPN — chi doi tunnel san sang.
            debugLog("[VPN] Dùng chung VPN (nguồn: \(owner), lượt giữ: \(lock.withLock { _vpnOwnerCount }))")
            for _ in 0..<30 {
                if Task.isCancelled { break }
                if await isTunnelReadyForCurrentNetwork() { return }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            lock.withLock { _vpnOwnerCount = max(0, _vpnOwnerCount - 1) }
            debugLog("[VPN] Chờ VPN quá 30 giây, nhả lượt (nguồn: \(owner))")
            throw OperationError.refreshVPNFailed(reason: "LocalDevVPN không kết nối được.")
        }

        // NVD Sideload 1.0 build 13: ghi nho VPN da bat san truoc khi
        // mo URL enable — neu tunnel khong san sang sau 30 giay thi CHI
        // nha luot, KHONG mo URL disable: VPN do nguoi dung bat tay
        // khong phai cua minh de tat. Truoc day tat luon VPN nguoi dung
        // bat san khi endpoint chua san sang, dung luc cai dang chay.
        let vpnWasAlreadyUp = Minimuxer.shared.network.activeInterfaces.contains {
            $0.name.lowercased().hasPrefix("utun")
        }
        debugLog("[VPN] Bật VPN (nguồn: \(owner), lượt giữ đầu tiên, VPN đã bật sẵn: \(vpnWasAlreadyUp ? "có" : "không"))")

        isBusy = true
        vpnEnabledByRefresh = true
        // open(_:) ban async tra Bool; goi truc tiep (tu hop sang MainActor)
        // thay vi MainActor.run — closure async khong ghep duoc voi
        // overload dong bo cua MainActor.run tren toolchain nay.
        let opened = await UIApplication.shared.open(Self.vpnEnableURL)
        guard opened else {
            isBusy = false
            vpnEnabledByRefresh = false
            lock.withLock { _vpnOwnerCount = max(0, _vpnOwnerCount - 1) }
            debugLog("[VPN] Không mở được LocalDevVPN (nguồn: \(owner))")
            throw OperationError.refreshVPNFailed(reason: "Không mở được LocalDevVPN.")
        }

        // Cho tunnel len: poll readiness 1 lan/giay, toi da 30 giay.
        // Task.sleep tam dung khi app o background nen 30 luot nay tuong
        // duong voi viec cho app quay lai foreground roi moi poll.
        var ready = false
        for _ in 0..<30 {
            if Task.isCancelled { break }
            if await isTunnelReadyForCurrentNetwork() {
                ready = true
                break
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        isBusy = false
        guard ready else {
            // Tunnel khong len — chi nha luot cua minh (khong reset
            // ca dem nhu truoc day — luot khac co the dang giu), va
            // chi tat VPN khi chinh lan nay vua bat no len.
            lock.withLock { _vpnOwnerCount = max(0, _vpnOwnerCount - 1) }
            if !vpnWasAlreadyUp {
                vpnEnabledByRefresh = false
                _ = await MainActor.run { UIApplication.shared.open(Self.vpnDisableURL) }
                debugLog("[VPN] Tunnel không lên sau 30 giây — tắt VPN do lần này bật (nguồn: \(owner))")
            } else {
                debugLog("[VPN] Tunnel không sẵn sàng sau 30 giây — giữ nguyên VPN người dùng đã bật (nguồn: \(owner))")
            }
            throw OperationError.refreshVPNFailed(reason: "LocalDevVPN không kết nối được.")
        }
        debugLog("[VPN] VPN sẵn sàng (nguồn: \(owner))")
    }

    /// Nha 1 luot so huu VPN. Chi tat VPN that khi khong con luot nao
    /// giu (dem ve 0); luot khac van giu thi de yen.
    private func releaseVPN(owner: String = "không rõ") async {
        var shouldTurnOff = false
        var remaining = 0
        lock.withLock {
            let wasHeld = _vpnOwnerCount > 0
            _vpnOwnerCount = max(0, _vpnOwnerCount - 1)
            remaining = _vpnOwnerCount
            shouldTurnOff = wasHeld && _vpnOwnerCount == 0
        }
        guard shouldTurnOff else {
            debugLog("[VPN] Nhả lượt giữ (nguồn: \(owner), còn \(remaining) lượt — không tắt VPN)")
            return
        }
        debugLog("[VPN] Tắt VPN — hết lượt giữ (nguồn: \(owner))")
        vpnEnabledByRefresh = false
        _ = await MainActor.run { UIApplication.shared.open(Self.vpnDisableURL) }
    }

    /// Chay `work` (gia han) trong cua so VPN: bat VPN neu can, chay xong
    /// thi tat lai (ca khi gia han that bai). Moi guard that bai deu chay
    /// `work` y nhu cu — wrapper khong bao gio chan gia han vi ly do cua
    /// rieng no, tru khi chinh no vua bat VPN ma khong ket noi duoc.
    func withVPNIfNeeded(_ work: @escaping () async throws -> Void, owner: String = "gia hạn") async throws {
        guard UserDefaults.standard.nvdVPNOnlyDuringRefresh else {
            try await work()
            return
        }
        // Gia han chay nen khong mo duoc app khac — chay y nhu cu.
        let appState = await MainActor.run { UIApplication.shared.applicationState }
        guard appState == .active else {
            try await work()
            return
        }
        // EMProxy/WireGuard la transport thay the — khong dung LocalDevVPN.
        guard !UserDefaults.standard.enableEMPforWireguard else {
            try await work()
            return
        }
        // Che do may chu remote khong dung VPN local.
        guard ConnectionConfig.shared.useLocalVPN else {
            try await work()
            return
        }
        // Chua cai LocalDevVPN — chay y nhu cu (loi noVPN hien co se bao).
        let canOpenVPN = await MainActor.run { UIApplication.shared.canOpenURL(Self.vpnSchemeURL) }
        guard canOpenVPN else {
            try await work()
            return
        }
        // VPN da bat san va san sang — khong cham gi den no.
        if await isTunnelReadyForCurrentNetwork() {
            try await work()
            return
        }
        // Bat VPN cho luot gia han nay (acquireVPN tu xu ly truong hop
        // luot cai dat hoac gia han khac dang giu: dung chung luot so
        // huu, khong mo enable lan 2; tat chi khi luot cuoi cung nha —
        // build 11). Nem loi neu khong bat duoc VPN / tunnel khong len.
        try await acquireVPN(owner: owner)

        var workError: Error?
        do {
            try await work()
        } catch {
            workError = error
        }
        await releaseVPN(owner: owner)
        if let workError {
            throw workError
        }
    }

    /// Bật VPN cho một lần cài app (NVD Sideload 1.0 §3.4, đường B —
    /// tự bật/tắt LocalDevVPN ngoài qua URL scheme; nhúng thật
    /// Network Extension chưa làm được, xem ARCHITECTURE §3.4).
    /// Chỉ bật khi "chỉ bật VPN khi gia hạn" đang bật và tunnel chưa
    /// sẵn sàng. KHÔNG bao giờ ném lỗi — cài đặt chạy y như cũ khi
    /// không bật được VPN (lỗi kết nối quen thuộc sẽ báo ở bước cài
    /// sau). Trả true khi lần gọi này đang giữ 1 lượt sở hữu VPN (bên
    /// gọi phải gọi endVPNForInstall() trong completion); false khi
    /// không giữ gì thêm (đã sẵn sàng / chế độ remote / EMProxy /
    /// không bật được). Lượt khác đang giữ VPN thì dùng chung lượt
    /// (không mở enable lần 2) — build 11.
    func beginVPNForInstall(owner: String = "cài đặt") async -> Bool {
        guard UserDefaults.standard.nvdVPNOnlyDuringRefresh else { return false }
        guard ConnectionConfig.shared.useLocalVPN else { return false }
        guard !UserDefaults.standard.enableEMPforWireguard else { return false }
        if await isTunnelReadyForCurrentNetwork() { return false }
        let canOpenVPN = await MainActor.run { UIApplication.shared.canOpenURL(Self.vpnSchemeURL) }
        guard canOpenVPN else { return false }

        do {
            try await acquireVPN(owner: owner)
            return true
        } catch {
            return false
        }
    }

    /// Tắt VPN sau khi cài xong — chỉ nhả lượt sở hữu của lần cài này;
    /// VPN chỉ tắt thật khi không còn lượt nào giữ (lượt gia hạn đang
    /// chạy song song vẫn giữ thì để yên). Không động vào VPN do người
    /// dùng bật sẵn (trường hợp đó begin đã trả false).
    func endVPNForInstall(owner: String = "cài đặt") async {
        guard vpnEnabledByRefresh else { return }
        await releaseVPN(owner: owner)
    }

    // MARK: - NVD Sideload 1.0 build 5: phoi hop voi tu dong hoa Phim tat 23:00.
    //
    // Action "Bat VPN" goi noteVPNEnabledByShortcut() khi bat VPN; luot
    // gia han chay sau do (action "Gia han ngay" hoac lich nen 23:00)
    // goi endVPNIfEnabledByShortcut() de tat VPN.
    // - Luot gia han vua chay xong (afterShortcutRefresh=true): tat luon.
    // - Lich nen 23:00 (afterShortcutRefresh=false): chi tat khi co da
    //   bat tu >10 phut truoc (don dep co cu) — tranh tat VPN khi tu dong
    //   hoa vua bat xong ma luot gia han cua no chua kip chay.
    // Tat VPN qua URL scheme chi co tac dung khi app dang foreground —
    // o background open() tra false ngay nen lan tat nay la "co gang het
    // suc"; buoc "Tat VPN" trong tu dong hoa (mo LocalDevVPN len
    // foreground) moi la cho tat chac chan. Khong bao gio nem loi.
    func noteVPNEnabledByShortcut() {
        UserDefaults.standard.nvdVPNEnabledByShortcutAt = Date().timeIntervalSince1970
    }

    func clearVPNEnabledByShortcut() {
        UserDefaults.standard.nvdVPNEnabledByShortcutAt = 0
    }

    func endVPNIfEnabledByShortcut(afterShortcutRefresh: Bool) async {
        let timestamp = UserDefaults.standard.nvdVPNEnabledByShortcutAt
        guard timestamp > 0 else { return }
        if !afterShortcutRefresh, Date().timeIntervalSince1970 - timestamp < 600 { return }
        // NVD Sideload 1.0 build 13: don dep tu dong khong duoc tat VPN
        // khi dang co luot cai dat/gia han giu no — doi luot do nha roi
        // tu tat (truoc day tat thang, bat ke dem so huu).
        let heldCount = lock.withLock { _vpnOwnerCount }
        guard heldCount == 0 else {
            debugLog("[VPN] Dọn dẹp VPN của phím tắt: đang có \(heldCount) lượt giữ — không tắt")
            return
        }
        UserDefaults.standard.nvdVPNEnabledByShortcutAt = 0
        debugLog("[VPN] Tắt VPN do phím tắt đã bật (dọn dẹp)")
        _ = await MainActor.run { UIApplication.shared.open(Self.vpnDisableURL) }
    }

    /// Tat VPN chi khi chinh wrapper nay da bat no. Goi sau moi lan gia
    /// han (thanh cong hay that bai) va khi app khoi dong lai.
    private func switchVPNOffIfEnabledByRefresh() async {
        guard vpnEnabledByRefresh else { return }
        // NVD Sideload 1.0 build 13: don dep luc mo app khong duoc vuot
        // qua dem so huu — neu dang co luot cai dat/gia han giu VPN thi
        // de yen, luot do tu tat khi xong (truoc day tat thang du dem
        // van > 0, VPN tat giua chung luc cai dang chay).
        let heldCount = lock.withLock { _vpnOwnerCount }
        guard heldCount == 0 else {
            debugLog("[VPN] Dọn dẹp lúc mở app: đang có \(heldCount) lượt giữ — không tắt VPN")
            return
        }
        debugLog("[VPN] Tắt VPN lúc mở app (dọn dẹp phiên trước)")
        vpnEnabledByRefresh = false
        _ = await MainActor.run { UIApplication.shared.open(Self.vpnDisableURL) }
    }

    /// Goi tu AppBootManager.performBootSequence(): neu app bi tat giua
    /// chung khi VPN dang bat (co nvdVPNEnabledByRefresh con true), tat
    /// VPN sau 8 giay.
    func cleanupVPNOnLaunchIfNeeded() {
        // NVD Sideload 1.0 build 5: neu tu dong hoa da bat VPN tu >10 phut
        // truoc ma app mo len lai (nghia la buoc "Tat VPN" trong tu dong
        // hoa khong chay) thi tat VPN luc nay — app dang foreground nen
        // open() co tac dung. Chay doc lap voi co nvdVPNEnabledByRefresh.
        if UserDefaults.standard.nvdVPNEnabledByShortcutAt > 0,
           Date().timeIntervalSince1970 - UserDefaults.standard.nvdVPNEnabledByShortcutAt > 600 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                Task { await self?.endVPNIfEnabledByShortcut(afterShortcutRefresh: false) }
            }
        }
        guard vpnEnabledByRefresh, !isBusy else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            Task { await self?.switchVPNOffIfEnabledByRefresh() }
        }
    }
}
