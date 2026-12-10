import Foundation

#if canImport(Darwin)
import Darwin
#endif

/// Trạng thái ghép đôi lưu bền — UserDefaults + sự hiện diện của tệp ghép nối.
/// Hàng ghép đôi hiện "Đã ghép đôi — NVD" khi `isPaired` đúng.
public enum NVDPairingState {
    static let pairedDefaultsKey = "NVD.Paired.v1"

    public static func isPaired(store: NVDPairingFileStore = NVDPairingFileStore()) -> Bool {
        UserDefaults.standard.bool(forKey: pairedDefaultsKey) || store.hasAnyPairingFile
    }

    public static func markPaired() {
        UserDefaults.standard.set(true, forKey: pairedDefaultsKey)
    }

    public static func markUnpaired() {
        UserDefaults.standard.set(false, forKey: pairedDefaultsKey)
    }
}

/// Phiên bản iOS — dùng ProcessInfo thay cho `#available(iOS 27, *)` để
/// skeleton biên dịch được với mọi SDK Xcode (iOS 27 chưa có trong SDK cũ).
public enum NVDDeviceInfo {
    public static var isIOS27OrLater: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }
}

/// Kho tệp ghép nối trong Documents — đường chính/đường phụ của UDID (§4.1).
/// - Lockdown (.mobiledevicepairing / pairingFile.plist): CÓ key UDID thật.
/// - Remote Pairing (.rppairing, tự ghép đôi iOS 27): KHÔNG có key UDID.
public final class NVDPairingFileStore {
    public static let remotePairingFileName = "PairingFile_RemoteRP.plist"
    public static let lockdownFileName = "PairingFile_Lockdown.plist"

    private let documentsDirectory: URL

    public init(documentsDirectory: URL? = nil) {
        self.documentsDirectory = documentsDirectory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    public var lockdownFileURL: URL {
        documentsDirectory.appendingPathComponent(Self.lockdownFileName)
    }

    public var remotePairingFileURL: URL {
        documentsDirectory.appendingPathComponent(Self.remotePairingFileName)
    }

    public var hasAnyPairingFile: Bool {
        FileManager.default.fileExists(atPath: lockdownFileURL.path)
            || FileManager.default.fileExists(atPath: remotePairingFileURL.path)
    }

    /// UDID thật từ tệp Lockdown đã lưu, nil nếu không có tệp / tệp RP / UDID sai định dạng.
    public func savedLockdownUDID() -> String? {
        NVDPairingFile.parseFile(at: lockdownFileURL)?.udid
    }

    /// Tệp RP đã lưu (nếu có) — chỉ để đối chiếu, KHÔNG lấy UDID từ đây.
    public func savedRemotePairing() -> NVDPairingFile.Parsed? {
        NVDPairingFile.parseFile(at: remotePairingFileURL)
    }

    @discardableResult
    public func savePairingFile(data: Data, kind: NVDPairingFile.FileKind) throws -> URL {
        let url = kind == .lockdown ? lockdownFileURL : remotePairingFileURL
        try data.write(to: url, options: .atomic)
        return url
    }
}

/// Điểm nối minimuxer — DeviceService KHÔNG gọi minimuxer trực tiếp.
/// Mọi cuộc gọi tunnel/pairing đi qua protocol này; implementation thật
/// (NVDMinimuxerGatewayAdapter, App/) nối vào minimuxer qua SPM ở bước nối dây
/// trong Xcode. Trên VM Linux / khi chưa nối, gateway = nil và fetchUDID trả
/// lỗi .gatewayNotInitialized phân biệt được (điểm gãy a).
/// Các hàm throw NVDUDIDError — adapter tự map lỗi minimuxer sang đúng case.
public protocol NVDMinimuxerGateway: AnyObject {
    /// Gateway đã khởi tạo với pairing file nạp xong chưa (điểm gãy a).
    var isInitialized: Bool { get }
    /// URL tệp ghép nối đã nạp (nil = chưa nạp — điểm gãy a).
    var pairingFileURL: URL? { get }
    /// Endpoint IP tới máy qua tunnel (nil = chưa có — điểm gãy b).
    var deviceEndpointIP: String? { get }
    /// Gateway có sẵn sàng cho tunnel không — kiểm tra TRƯỚC fetchUDID (điểm gãy e).
    var isReady: Bool { get }
    var readinessFailureReason: String? { get }

    /// Mở/kiểm tra kết nối RP tới máy. Lỗi -> .pairingFailed(code).
    func ensureRPConnection() throws
    /// Tạo pairing qua tunnel tới endpoint + cổng RP. Lỗi -> .pairingFailed(code).
    func createRPPairing(endpointIP: String, remotePairingPort: UInt16) throws
    /// Kết nối lockdown qua RSD. Lỗi -> .lockdownFailed(code, message).
    func lockdownConnectRSD() throws
    /// Đọc giá trị lockdown (vd "UniqueDeviceID"). Lỗi -> .lockdownFailed.
    func lockdownGetValue(key: String) throws -> String?
    /// Nạp lại tệp ghép nối sau khi pair xong. Lỗi PHẢI hiện cho người dùng.
    func reloadPairingFile(from url: URL) throws
}

/// Khám phá cổng RP/RSD qua Bonjour — KHÔNG hardcode cổng RSD.
/// Service `_remotepairing._tcp.`; không tìm được thì trả nil và DeviceService
/// báo .pairingPortNotFound, không thử mò cổng (plan §4.1).
public protocol NVDRemotePairingDiscovery: AnyObject {
    func discoverRemotePairingPort(timeout: TimeInterval) async -> UInt16?
}

/// DeviceService — nơi DUY NHẤT nói chuyện với minimuxer (qua protocol trên).
/// Lấy UDID theo đúng thứ tự UDID-first đã chốt (plan §4.1), mỗi bước ghi log
/// với category [pairing]/[tunnel]. KHÔNG BAO GIỜ dịch lỗi UDID thành lỗi VPN —
/// kiểm tra VPN nằm ở NVDVPNProbe, tách hoàn toàn.
public final class NVDDeviceService {
    public enum UDIDSource: String, Equatable {
        case mobileGestalt
        case pairingFile
        case tunnel
    }

    public struct UDIDResult: Equatable {
        public let udid: String
        public let source: UDIDSource
    }

    private let gateway: NVDMinimuxerGateway?
    private let pairingFiles: NVDPairingFileStore
    private let discovery: NVDRemotePairingDiscovery?
    private let log: NVDDiagnosticsLog

    public init(
        gateway: NVDMinimuxerGateway?,
        pairingFiles: NVDPairingFileStore = NVDPairingFileStore(),
        discovery: NVDRemotePairingDiscovery? = nil,
        log: NVDDiagnosticsLog = .shared
    ) {
        self.gateway = gateway
        self.pairingFiles = pairingFiles
        self.discovery = discovery
        self.log = log
    }

    /// Thứ tự UDID-first đã chốt (plan §4.1):
    /// 1. MobileGestalt MGCopyAnswer (nil trên bản ad-hoc là bình thường)
    /// 2. Tệp ghép nối Lockdown đã lưu (parse plist, lấy key UDID)
    /// 3. Tunnel minimuxer (ensureRPConnection -> tạo RP pairing -> RSD ->
    ///    lockdownd get UniqueDeviceID)
    /// Anisette device ID CHỈ hiển thị (M3), không bao giờ dùng đăng ký thiết bị.
    public func fetchUDID() async throws -> UDIDResult {
        // 1. MobileGestalt — chỉ có tác dụng dưới TrollStore.
        if let udid = Self.mobileGestaltUDID(), NVDUDID.isRealUDID(udid) {
            log.log(.tunnel, "UDID lấy từ MobileGestalt")
            return UDIDResult(udid: udid, source: .mobileGestalt)
        }
        log.log(.tunnel, "MobileGestalt UniqueDeviceID = nil (bình thường trên bản ad-hoc)")

        // 2. Tệp ghép nối Lockdown đã lưu — ĐƯỜNG CHÍNH (có UDID thật).
        if let udid = pairingFiles.savedLockdownUDID() {
            log.log(.pairing, "UDID lấy từ tệp ghép nối Lockdown đã lưu")
            return UDIDResult(udid: udid, source: .pairingFile)
        }
        if pairingFiles.savedRemotePairing() != nil {
            log.log(.pairing, "Tệp RP đã lưu không có key UDID (chỉ có identifier UUID) — " +
                    "không dùng làm UDID, chuyển sang tunnel")
        } else {
            log.log(.pairing, "Không có tệp ghép nối đã lưu")
        }

        // 3. Tunnel minimuxer.
        return try await fetchUDIDViaTunnel()
    }

    private func fetchUDIDViaTunnel() async throws -> UDIDResult {
        // (a) Gateway chưa khởi tạo / pairingFile nil.
        guard let gateway, gateway.isInitialized, gateway.pairingFileURL != nil else {
            log.log(.tunnel, "Điểm gãy (a): gateway minimuxer chưa khởi tạo hoặc pairingFile nil")
            throw NVDUDIDError.gatewayNotInitialized
        }
        // (e) Readiness gate TRƯỚC khi chạm tunnel — không để lỗi readiness
        // bị gộp vào lỗi UDID như build cũ (isReady gọi fetchUDID).
        guard gateway.isReady else {
            let reason = gateway.readinessFailureReason ?? "không rõ lý do"
            log.log(.tunnel, "Điểm gãy (e): readiness check thất bại trước fetchUDID: \(reason)")
            throw NVDUDIDError.readinessCheckFailed(reason: reason)
        }
        // (b) deviceEndpointIp nil.
        guard let endpointIP = gateway.deviceEndpointIP else {
            log.log(.tunnel, "Điểm gãy (b): deviceEndpointIp nil")
            throw NVDUDIDError.endpointUnavailable
        }
        log.log(.tunnel, "Tunnel: endpoint đã có, mở kết nối RP")

        do {
            try gateway.ensureRPConnection()
        } catch let error as NVDUDIDError {
            log.log(.tunnel, "Điểm gãy (c): ensureRPConnection lỗi: \(error.userMessage)")
            throw error
        } catch {
            log.log(.tunnel, "Điểm gãy (c): ensureRPConnection lỗi không rõ: \(error)")
            throw NVDUDIDError.pairingFailed(code: -1)
        }

        // Cổng RP/RSD qua Bonjour — KHÔNG hardcode cổng RSD.
        guard let discovery else {
            log.log(.tunnel, "Điểm gãy: không có Bonjour discovery — không mò cổng RSD")
            throw NVDUDIDError.pairingPortNotFound
        }
        guard let port = await discovery.discoverRemotePairingPort(timeout: 5) else {
            log.log(.tunnel, "Điểm gãy: Bonjour _remotepairing._tcp. không tìm được cổng — " +
                    "báo .pairingPortNotFound, không thử mò cổng")
            throw NVDUDIDError.pairingPortNotFound
        }
        log.log(.tunnel, "Bonjour tìm được cổng RP/RSD: \(port)")

        // (c) tunnel_create_rppairing lỗi — sai cổng RP hoặc RSD không nghe.
        do {
            try gateway.createRPPairing(endpointIP: endpointIP, remotePairingPort: port)
        } catch let error as NVDUDIDError {
            log.log(.tunnel, "Điểm gãy (c): tunnel_create_rppairing lỗi: \(error.userMessage)")
            throw error
        } catch {
            log.log(.tunnel, "Điểm gãy (c): tunnel_create_rppairing lỗi không rõ: \(error)")
            throw NVDUDIDError.pairingFailed(code: -1)
        }

        // (d) lockdownd_connect_rsd / lockdownd_get_value lỗi.
        do {
            try gateway.lockdownConnectRSD()
            guard let value = try gateway.lockdownGetValue(key: "UniqueDeviceID"),
                  NVDUDID.isRealUDID(value) else {
                log.log(.tunnel, "Điểm gãy (d): lockdownd_get_value không trả UDID thật")
                throw NVDUDIDError.lockdownFailed(code: -1, message: "không có giá trị UniqueDeviceID")
            }
            log.log(.tunnel, "UDID thật lấy được qua tunnel (định dạng 8-16)")
            return UDIDResult(udid: value, source: .tunnel)
        } catch let error as NVDUDIDError {
            log.log(.tunnel, "Điểm gãy (d): lockdownd lỗi: \(error.userMessage)")
            throw error
        } catch {
            log.log(.tunnel, "Điểm gãy (d): lockdownd lỗi không rõ: \(error)")
            throw NVDUDIDError.lockdownFailed(code: -1, message: "\(error)")
        }
    }

    /// MobileGestalt qua dlopen/dlsym — chỉ có tác dụng dưới TrollStore.
    /// Bản ad-hoc trả nil là bình thường, chỉ ghi log, không báo lỗi.
    /// Chỉ chạy trên thiết bị Apple; trên Linux trả nil.
    static func mobileGestaltUDID() -> String? {
#if canImport(Darwin)
        guard let handle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        typealias MGCopyAnswerFn = @convention(c) (CFString) -> CFTypeRef?
        guard let sym = dlsym(handle, "MGCopyAnswer") else { return nil }
        let fn = unsafeBitCast(sym, to: MGCopyAnswerFn.self)
        guard let value = fn("UniqueDeviceID" as CFString) else { return nil }
        return value as? String
#else
        return nil
#endif
    }
}
