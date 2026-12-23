// NVDDeviceUDIDResolver.swift — NVD Sideload 1.0 build 1.
//
// Đăng ký thiết bị "UDID-first": lấy UDID thật của máy theo thứ tự,
// thử lần lượt cho tới khi được — KHÔNG phụ thuộc peer discovery của
// tunnel (đường này vẫn kẹt khi route trong LocalDevVPN thiếu, xem
// NOTES build 5–7 (ban cu):
//   1. MobileGestalt MGCopyAnswer("UniqueDeviceID") qua dlopen/dlsym —
//      chỉ chạy khi app có entitlement mở rộng (bản cài vĩnh viễn); bản
//      ad-hoc ký thường trả null — code chịu được null, không crash,
//      không báo lỗi dọa.
//   2. File ghép nối đã nhập (.mobiledevicepairing / PairingFile_*.plist
//      trong Documents, hoặc pairingFile.plist trong App Group) — đọc
//      khóa UDID trong plist.
//   3. Anisette device ID — CHỈ là mã định danh Anisette (UUID tự sinh),
//      KHÔNG phải UDID thật: chỉ hiển thị để đối chiếu, KHÔNG bao giờ
//      dùng đăng ký thiết bị trên portal, KHÔNG lưu vào Keychain.
//   4. Peer discovery qua tunnel (safeFetchUDID: ensureMinimuxerReady
//      + fetchUDID, override-rescue). Build 10: truoc day dung
//      fetchUDID tran o day — xem ghi chu trong resolve().
//
// Nguyên lý học từ SWSideload (lekhanh9, không có license — chỉ học
// nguyên lý, KHÔNG copy code): thử 3 đường đọc UDID tại chỗ rồi mới
// tới Anisette/tunnel. Code dưới đây viết mới hoàn toàn cho NVD Sideload.
//
// KHÔNG chạm logic ký/cài/gia hạn/Anisette: file này chỉ ĐỌC UDID.
// fetchUDID() gốc giữ nguyên — AppBootManager dùng nó làm bài kiểm tra
// kết nối tunnel, nên không được "rút ngắn" bằng UDID tại chỗ ở đó.

import Darwin
import Foundation

/// UDID kèm nguồn — để màn hình hiển thị rõ UDID lấy từ đâu.
struct NVDDeviceUDID: Equatable {
    enum Source: String {
        case mobileGestalt = "MobileGestalt"
        case pairingFile = "PairingFile"
        case anisette = "Anisette"
        case tunnel = "Tunnel"

        /// Nhãn tiếng Việt trung tính cho màn Cấu hình kết nối.
        var displayName: String {
            switch self {
            case .mobileGestalt: return "Thiết bị (MobileGestalt)"
            case .pairingFile: return "Tệp ghép nối"
            case .anisette: return "Anisette (không phải UDID thật)"
            case .tunnel: return "VPN (\(RefreshVPNController.currentProvider.displayName))"
            }
        }
    }

    let udid: String
    let source: Source

    /// Chỉ UDID thật của máy mới được dùng đăng ký thiết bị / lưu Keychain.
    var isRealDeviceUDID: Bool {
        source == .mobileGestalt || source == .pairingFile || source == .tunnel
    }
}

enum NVDDeviceUDIDResolver {
    /// NVD 1.2 build 12: loi that cua lan lay UDID qua tunnel gan nhat.
    nonisolated(unsafe) static var lastTunnelError: String?


    /// Thử lần lượt 4 nguồn, trả về nguồn đầu tiên có UDID.
    /// Thứ tự: MobileGestalt → file ghép nối → tunnel → Anisette.
    /// Anisette LUÔN có giá trị (UUID tự sinh) nên phải để CUỐI:
    /// để trước tunnel thì tunnel không bao giờ được thử (lỗi lộ ra
    /// ở 1.2 build 3: test kết nối luôn ra hộp Anisette dù VPN bật).
    /// `allowTunnel = false` thì bỏ qua tunnel, Anisette là fallback
    /// cuối (dùng cho màn kiểm tra khi người dùng chưa muốn chạm tới
    /// tunnel).
    static func resolve(allowTunnel: Bool = true) async -> NVDDeviceUDID? {
        if let udid = mobileGestaltUDID() {
            return NVDDeviceUDID(udid: udid, source: .mobileGestalt)
        }
        if let udid = pairingFileUDID() {
            return NVDDeviceUDID(udid: udid, source: .pairingFile)
        }
        // NVD 1.2 build 10 (muc 1): dung safeFetchUDID thay cho
        // fetchUDID tran — buoc tunnel truoc day goi thang
        // minimuxer.core.fetchUDID() ma khong dam bao minimuxer san
        // sang: sau khi tu ghep doi tren iOS 27, tep RP khong co khoa
        // UDID (chi co "identifier" dang UUID — build 3 co tinh khong
        // doc) nen 2 duong tai cho deu trong, endpoint tunnel thi chua
        // duoc dat lai (nap lai tep moi loi khi VPN tat, hoac endpoint
        // cu theo co giao thuc cu) nen fetchUDID nem loi ngay va
        // resolver roi thang xuong Anisette — dung trieu chung anh bao
        // o build 9 ("Da ghep doi — NVD, Da luu tep ghep noi" nhung
        // "Kiem tra ket noi" bao "Khong lay duoc UDID that. Ma
        // Anisette: D6D645C3-…"). safeFetchUDID chay
        // ensureMinimuxerReady() truoc: ap fallback peer LocalDevVPN
        // /32 (10.7.0.1 roi peer Wi-Fi), bind lai cau hinh, thu lai
        // readiness 1 lan roi moi fetch — dung duong ma luong dang ky
        // thiet bi (safeFetchUDID) van dung. Loi o day van roi xuong
        // Anisette nhu cu (chi hien thi, khong dung dang ky).
        if allowTunnel {
            // NVD 1.2 build 11: tat 4G truoc khi di tunnel (giong
            // DeviceRegistrationFlow) — khong co Wi-Fi thi loopback chi
            // chay khi du lieu di dong dang tat.
            await CellularRefreshManager.shared.turnOffDataIfNeeded()
            // NVD 1.2 build 12: giu lai loi that de "Kiem tra ket noi" hien.
            var tunnelUDID: String? = nil
            do {
                tunnelUDID = try await safeFetchUDID(forceLive: true)
                lastTunnelError = nil
            } catch {
                lastTunnelError = String(describing: error)
            }
            await CellularRefreshManager.shared.turnOnDataIfNeeded(addOnDelay: 2.0)
            if let udid = tunnelUDID, !udid.isEmpty {
                return NVDDeviceUDID(udid: udid, source: .tunnel)
            }
        }
        if let udid = await anisetteDeviceID() {
            return NVDDeviceUDID(udid: udid, source: .anisette)
        }
        return nil
    }

    // MARK: - Cache Keychain (NVD 1.2 build 5)

    /// UDID đã lưu trong Keychain — CHỈ trả về khi đúng dạng UDID thật
    /// (40 hex hoặc 8-16). Giá trị sai dạng (vd mã phiên RP dạng UUID
    /// 8-4-4-4-12 còn sót từ build 2, khi udidFromPairingPlist còn đọc
    /// nhầm "identifier") thì XÓA ngay và trả nil để bên gọi fetch live
    /// lại — không bao giờ dùng mã sai để đăng ký thiết bị hay ký lại
    /// (đó là nguyên nhân nghi ngờ nhất của lỗi 0xe8008015 sau revoke).
    static func validatedCachedUDID() -> String? {
        guard let cached = Keychain.shared.deviceUDID, !cached.isEmpty else {
            return nil
        }
        let clean = cached.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRealUDIDFormat(clean) else {
            debugLog("[NVDDeviceUDIDResolver] Bo UDID da luu sai dang, fetch live lai.")
            Keychain.shared.deviceUDID = nil
            return nil
        }
        return clean
    }

    /// Xóa UDID đã lưu nếu nó sai dạng. Trả true khi đã xóa (để bên gọi
    /// biết mà hạ các cờ đã bật dựa trên mã sai đó, vd isDeviceRegistered).
    /// Trả false khi cache trống hoặc đã đúng dạng (không động vào).
    @discardableResult
    static func purgeInvalidCachedUDID() -> Bool {
        guard let cached = Keychain.shared.deviceUDID, !cached.isEmpty else {
            return false
        }
        let clean = cached.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isRealUDIDFormat(clean) else { return false }
        debugLog("[NVDDeviceUDIDResolver] Xoa UDID da luu sai dang.")
        Keychain.shared.deviceUDID = nil
        return true
    }

    /// Chỉ các nguồn tại chỗ (1–2): UDID thật không cần mạng/tunnel.
    /// Dùng trước khi gọi fetchUDID() ở những chỗ chỉ cần biết UDID
    /// (đối chiếu thiết bị đã đăng ký trên portal).
    static func localDeviceUDID() -> NVDDeviceUDID? {
        if let udid = mobileGestaltUDID() {
            return NVDDeviceUDID(udid: udid, source: .mobileGestalt)
        }
        if let udid = pairingFileUDID() {
            return NVDDeviceUDID(udid: udid, source: .pairingFile)
        }
        return nil
    }

    // MARK: - 1. MobileGestalt

    /// Đọc UniqueDeviceID qua libMobileGestalt. Trả nil khi app không
    /// có entitlement mở rộng (bản ad-hoc) — không crash, không lỗi.
    static func mobileGestaltUDID() -> String? {
        #if targetEnvironment(simulator)
        return nil
        #else
        guard let handle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY) else {
            return nil
        }
        defer { dlclose(handle) }
        guard let sym = dlsym(handle, "MGCopyAnswer") else { return nil }
        typealias MGCopyAnswerFn = @convention(c) (CFString) -> Unmanaged<CFTypeRef>?
        let fn = unsafeBitCast(sym, to: MGCopyAnswerFn.self)
        guard let value = fn("UniqueDeviceID" as CFString)?.takeRetainedValue() as? String else {
            return nil
        }
        let udid = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // NVD 1.2 build 5: chi tra UDID dung dang that (phong thu,
        // MGCopyAnswer tra UDID that that — khong bao gio la UUID).
        guard !udid.isEmpty, isRealUDIDFormat(udid) else { return nil }
        return udid
        #endif
    }

    // MARK: - 2. File ghép nối đã nhập

    /// Đọc khóa UDID trong các file ghép nối đã nhập: 3 tên file chuẩn
    /// của PairingFileManager trong Documents + pairingFile.plist trong
    /// App Group (file do app khác / lần nhập trước để lại).
    static func pairingFileUDID() -> String? {
        let fm = FileManager.default
        var candidates: [URL] = []
        let docs = fm.documentsDirectory
        candidates.append(docs.appendingPathComponent(AppConstants.Pairing.lockdownPairingFileName))
        candidates.append(docs.appendingPathComponent(AppConstants.Pairing.remotePairingFileName))
        candidates.append(docs.appendingPathComponent(AppConstants.Pairing.legacyPairingFileName))
        if let groupURL = fm.containerURL(forSecurityApplicationGroupIdentifier: Bundle.baseAltStoreAppGroupID) {
            candidates.append(groupURL.appendingPathComponent("pairingFile.plist"))
        }
        for url in candidates {
            if let udid = udidFromPairingPlist(at: url) {
                debugLog("[NVDDeviceUDIDResolver] UDID tu tep ghep noi: \(url.lastPathComponent)")
                return udid
            }
        }
        // Đường dự phòng: nội dung file đã lưu qua PairingFileManager —
        // parse lại như plist thô (không dùng KVC: key lạ sẽ ném
        // exception). Nội dung thường là XML plist của lockdown.
        if let content = PairingFileManager.shared.fetchPairingFile(),
           let data = content.data(using: .utf8),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let udid = plist["UDID"] as? String {
            let clean = udid.trimmingCharacters(in: .whitespacesAndNewlines)
            // NVD 1.2 build 5: duong du phong nay truoc day khong kiem
            // tra dang — khoa UDID chua UUID cung lot qua. Chi tra khi
            // dung dang that, giong udidFromPairingPlist.
            if isRealUDIDFormat(clean) { return clean }
        }
        return nil
    }

    private static func udidFromPairingPlist(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        // NVD 1.2 build 3 (muc 4): chi nhan khoa UDID that. KHONG doc
        // "identifier" — file Remote Pairing chi co "identifier" (ma
        // phien RP dang UUID), doc nham se tra ma phien lam UDID.
        for key in ["UDID", "UniqueDeviceID"] {
            if let udid = plist[key] as? String {
                let clean = udid.trimmingCharacters(in: .whitespacesAndNewlines)
                if isRealUDIDFormat(clean) { return clean }
            }
        }
        return nil
    }

    /// UDID that: 40 ky tu hex (may doi cu), hoac 8 hex + "-" + 16 hex
    /// (25 ky tu, may doi moi — vd: 00008130-XXXXXXXXXXXXXXXX). Tu choi
    /// UUID dang 8-4-4-4-12 (36 ky tu) — vd ma "identifier" trong file RP.
    /// CHU Y: brief goc chi ghi "40 ky tu hex, khong gach ngang" — sai
    /// voi may doi moi (UDID that cua may chinh la dang 25 ky tu co
    /// gach ngang); kiem tra nay nhan ca 2 dang that, chi loai UUID.
    /// NVD 1.2 build 5: de internal (khong private) de MinimuxerWrapper
    /// dung chung khi doc/ghi cache — moi cho cham Keychain.deviceUDID
    /// deu phai qua kiem tra nay.
    static func isRealUDIDFormat(_ value: String) -> Bool {
        if value.count == 40 {
            return value.allSatisfy { $0.isHexDigit }
        }
        if value.count == 25 {
            let parts = value.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 8, parts[1].count == 16 else { return false }
            return parts[0].allSatisfy { $0.isHexDigit } && parts[1].allSatisfy { $0.isHexDigit }
        }
        return false
    }

    // MARK: - 3. Anisette device ID (không phải UDID thật)

    /// UUID Anisette ổn định của máy (dùng cho header Anisette). Chỉ
    /// để hiển thị/đối chiếu — không dùng đăng ký thiết bị.
    static func anisetteDeviceID() async -> String? {
        let uuid = await AnisetteConfigManager.shared.resolveDeviceIdentifier().uuidString.uppercased()
        return uuid.isEmpty ? nil : uuid
    }
}

/// Lấy UDID để đối chiếu/đăng ký thiết bị: thử UDID tại chỗ trước,
/// chỉ khi không có mới dùng tunnel (safeFetchUDID — dam bao minimuxer
/// san sang truoc khi fetch, giong resolve(); xem ghi chu o tren).
/// UDID thật lấy được thì lưu vào Keychain như fetchUDID vẫn làm để
/// lần sau dùng nhanh.
func resolveDeviceUDIDForRegistration() async throws -> String {
    if let local = NVDDeviceUDIDResolver.localDeviceUDID() {
        Keychain.shared.deviceUDID = local.udid
        return local.udid
    }
    return try await safeFetchUDID()
}
