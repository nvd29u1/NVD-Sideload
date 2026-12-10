import Foundation

/// ĐIỂM NỐI M2 — adapter minimuxer thật, chỉ biên dịch khi SPM đã nối minimuxer.
/// Symbol thật đã kiểm chứng 10/12 (xem /tmp/m7-symbols.md):
/// - `Minimuxer.shared: Minimuxer` (MinimuxerFacade), `core: any MinimuxerAPI`,
///   `gateway: any DeviceGatewayAPI`, `network: any NetworkObserverAPI`
///   (minimuxer/Sources/MinimuxerApi.swift).
/// - `MinimuxerAPI.start(pairingFile: String, mountPath: String, preferred:)` —
///   pairingFile là NỘI DUNG tệp (String), không phải đường dẫn.
/// - `MinimuxerAPI.isReady(withNetworkCheck:withDDIMountCheck:) async -> Result<Bool, MinimuxerError>`
/// - `MinimuxerAPI.fetchUDID() async throws -> String` — BÊN TRONG nó tự gọi
///   ensureRPConnection -> tunnel_create_rppairing_with_options -> lockdownd
///   (IdeviceGateway.swift, các hàm này là private/C-level, app KHÔNG gọi trực tiếp được).
/// - `DeviceGatewayAPI.getLockdownValue(key:) async throws -> String` — tương đương
///   lockdownd_connect_rsd + lockdownd_get_value.
/// - `DeviceGatewayAPI.setDeviceEndpointIp(_:)`, `Minimuxer.set(MinimuxerParams(remotePairingPort:))`.
/// - `MinimuxerAPI.reinitializePairingData(pairingFile: String)` — nạp lại tệp mới.
/// - `MinimuxerAPI.isPairingFileLoaded: Bool` (sync).
/// - `ConnectionConfigBinding` — tunnelPeerIp lấy qua callback setTunnelPeerIp
///   (mẫu code cũ MinimuxerWrapper.bindConnectionConfig).
/// - `MinimuxerConstants.remotePairingPort = 49152` (`import Minimuxer` re-export
///   MinimuxerCommon qua typealias).
/// HẠN CHẾ ĐÃ BIẾT: protocol NVDMinimuxerGateway dùng method SYNC, còn API
/// minimuxer là ASYNC — adapter dùng cầu NVDBlockingBridge (Task.detached +
/// semaphore). Cầu này chạy trên thread pool, không deadlock, nhưng sẽ đứng
/// UI nếu gọi trực tiếp từ @MainActor khi việc async chờ lâu. DeviceService
/// gọi từ Task async nên chấp nhận được ở M7; bước sau nên đổi protocol sang
/// async (xem /tmp/m7-symbols.md).
/// `MinimuxerError` KHÔNG có mã số nguyên public — mọi chỗ cần code đều dùng -1
/// và ghi rõ description vào log.
#if canImport(Minimuxer)
import Minimuxer

/// Cầu sync -> async cho protocol NVDMinimuxerGateway (method sync) gọi API
/// async của minimuxer. Chạy việc async trên Task.detached rồi chờ bằng
/// semaphore — việc detached không cần main thread nên không deadlock.
private enum NVDBlockingBridge {
    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<T, Error>?
        func set(_ value: Result<T, Error>) { lock.withLock { result = value } }
        func take() -> Result<T, Error>? { lock.withLock { result } }
    }

    static func run<T>(_ operation: @escaping @Sendable () async throws -> T) throws -> T {
        let box = Box<T>()
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            do { box.set(.success(try await operation())) }
            catch { box.set(.failure(error)) }
            semaphore.signal()
        }
        semaphore.wait()
        return try (box.take() ?? .failure(CancellationError())).get()
    }
}

/// Giá trị có khóa — dùng cho state adapter đọc/ghi từ nhiều thread
/// (callback binding của minimuxer chạy ngoài main thread).
private final class NVDLockedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ initial: T) { value = initial }
    func get() -> T { lock.withLock { value } }
    func set(_ newValue: T) { lock.withLock { value = newValue } }
}

/// Adapter minimuxer thật — nắm giữ gateway của minimuxer và map lỗi của nó
/// sang NVDUDIDError phân biệt từng điểm gãy. KHÔNG gọi trực tiếp từ App —
/// chỉ DeviceService nói chuyện với gateway qua protocol NVDMinimuxerGateway.
final class NVDMinimuxerGatewayAdapter: NVDMinimuxerGateway {
    private let pairingFileURLValue: NVDLockedValue<URL>
    /// Endpoint IP tới máy qua tunnel — minimuxer đẩy qua callback
    /// setTunnelPeerIp của ConnectionConfigBinding (bind lúc makeIfAvailable).
    private let tunnelPeerIP = NVDLockedValue<String?>(nil)
    /// Lý do readiness thất bại lần gần nhất (cho readinessFailureReason).
    private let lastReadinessReason = NVDLockedValue<String?>(nil)
    /// UDID thật lấy được qua fetchUDID/getLockdownValue — dùng lại cho
    /// lockdownGetValue("UniqueDeviceID") để khỏi chạm tunnel lần nữa.
    private let cachedUDID = NVDLockedValue<String?>(nil)
    private let log = NVDDiagnosticsLog.shared

    init(pairingFileURL: URL) {
        self.pairingFileURLValue = NVDLockedValue(pairingFileURL)
    }

    static func makeIfAvailable() -> NVDMinimuxerGateway? {
        let store = NVDPairingFileStore()
        // Ưu tiên tệp Lockdown (có UDID thật), sau đó tới tệp RP.
        let fileURL: URL
        if FileManager.default.fileExists(atPath: store.lockdownFileURL.path) {
            fileURL = store.lockdownFileURL
        } else if FileManager.default.fileExists(atPath: store.remotePairingFileURL.path) {
            fileURL = store.remotePairingFileURL
        } else {
            NVDDiagnosticsLog.shared.log(.tunnel,
                "minimuxer: không có tệp ghép nối trong Documents — gateway = nil, điểm gãy (a)")
            return nil
        }
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8),
              !content.isEmpty else {
            NVDDiagnosticsLog.shared.log(.tunnel,
                "minimuxer: không đọc được nội dung tệp ghép nối \(fileURL.lastPathComponent)")
            return nil
        }
        let adapter = NVDMinimuxerGatewayAdapter(pairingFileURL: fileURL)
        // Backend mặc định của Minimuxer.shared đã là .idevice, cổng RP mặc
        // định 49152 — set lại tường minh để không phụ thuộc giá trị mặc định.
        Minimuxer.shared.set(MinimuxerParams(
            backend: .idevice,
            remotePairingPort: MinimuxerConstants.remotePairingPort))
        do {
            // Bind TRƯỚC start (mẫu code cũ MinimuxerWrapper.minimuxerStart):
            // binding cho minimuxer biết chế độ LocalDevVPN + hứng tunnelPeerIp.
            // core.start(pairingFile:) nhận NỘI DUNG tệp, mountPath là thư mục Documents.
            // (Tính binding trước cầu bridge để closure async không giữ adapter.)
            let binding = adapter.makeBinding()
            let docs = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            try NVDBlockingBridge.run {
                await Minimuxer.shared.core.bindConnectionConfig(binding)
                try await Minimuxer.shared.core.start(
                    pairingFile: content, mountPath: docs.absoluteString, preferred: nil)
            }
        } catch {
            NVDDiagnosticsLog.shared.log(.tunnel,
                "minimuxer: core.start thất bại (\(error)) — gateway = nil, điểm gãy (a)")
            return nil
        }
        return adapter
    }

    /// Binding cho minimuxer: chế độ LocalDevVPN, hứng tunnelPeerIp.
    /// Các callback còn lại là no-op có chủ đích — rewrite chưa có màn
    /// Connection Config như code cũ; cổng RP/RSD do DeviceService truyền
    /// qua createRPPairing + Bonjour discovery, không mò trong binding.
    private func makeBinding() -> ConnectionConfigBinding {
        ConnectionConfigBinding(
            setTunnelIfaceIp: { _ in },
            setTunnelPeerIp: { [tunnelPeerIP] ip in tunnelPeerIP.set(ip) },
            setTunnelPeerSubnetMask: { _ in },
            setTunnelPeerReachable: { _ in },
            setTunnelIfaceSubnetMask: { _ in },
            getRemoteServerIp: { "" },
            setRemoteReachable: { _ in },
            getOverrideTunnelPeerIp: { "" },
            setOverrideTunnelPeerReachable: { _ in },
            getConnectionMode: { .localVPN },
            resolveServicePort: { servicePort in servicePort }
        )
    }

    private static func logStatic(_ message: String) {
        NVDDiagnosticsLog.shared.log(.tunnel, message)
    }

    var isInitialized: Bool {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: MinimuxerAPI.isPairingFileLoaded (sync).
        Minimuxer.shared.core.isPairingFileLoaded
    }

    var pairingFileURL: URL? {
        pairingFileURLValue.get()
    }

    var deviceEndpointIP: String? {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: callback setTunnelPeerIp của binding.
        // Nil = minimuxer chưa đẩy endpoint về — DeviceService báo điểm gãy (b).
        tunnelPeerIP.get()
    }

    var isReady: Bool {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: core.isReady(withNetworkCheck:withDDIMountCheck:).
        // Bỏ kiểm tra Wi-Fi khi đã có utun 10.7.* (mẫu code cũ isMinimuxerReady,
        // build 12: loopback VPN vẫn tới được máy khi không có Wi-Fi).
        let hasUTun = Minimuxer.shared.network.activeInterfaces.contains {
            $0.name.lowercased().hasPrefix("utun") && $0.ip.hasPrefix("10.7.")
        }
        do {
            let result = try NVDBlockingBridge.run {
                await Minimuxer.shared.core.isReady(
                    withNetworkCheck: !hasUTun, withDDIMountCheck: false)
            }
            switch result {
            case .success(true):
                lastReadinessReason.set(nil)
                return true
            case .success(false):
                lastReadinessReason.set("minimuxer báo chưa sẵn sàng (isReady = false)")
                return false
            case .failure(let error):
                let reason = Minimuxer.shared.core.describeError(error)
                lastReadinessReason.set(reason)
                log.log(.tunnel, "isReady thất bại: \(reason)")
                return false
            }
        } catch {
            lastReadinessReason.set("\(error)")
            return false
        }
    }

    var readinessFailureReason: String? {
        lastReadinessReason.get() ?? "gateway minimuxer chưa được khởi tạo ở bước nối dây"
    }

    func ensureRPConnection() throws {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: MinimuxerAPI.fetchUDID() — bên trong nó tự
        // gọi ensureRPConnection (private) -> tunnel_create_rppairing_with_options
        // -> lockdownd, nên gọi fetchUDID ở đây là cách duy nhất qua API public
        // để chứng minh kết nối RP đã mở. UDID lấy được cache lại cho
        // lockdownGetValue("UniqueDeviceID") dùng sau.
        // MinimuxerError không có mã số nguyên public -> code -1, log rõ description.
        do {
            let udid = try NVDBlockingBridge.run {
                try await Minimuxer.shared.core.fetchUDID()
            }
            if !udid.isEmpty { cachedUDID.set(udid) }
        } catch let error as MinimuxerError {
            let reason = Minimuxer.shared.core.describeError(error)
            log.log(.tunnel, "ensureRPConnection (core.fetchUDID) lỗi: \(reason)")
            throw NVDUDIDError.pairingFailed(code: -1)
        } catch {
            log.log(.tunnel, "ensureRPConnection lỗi không rõ: \(error)")
            throw NVDUDIDError.pairingFailed(code: -1)
        }
    }

    func createRPPairing(endpointIP: String, remotePairingPort: UInt16) throws {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: DeviceGatewayAPI.setDeviceEndpointIp(_:) +
        // Minimuxer.set(MinimuxerParams(remotePairingPort:)) — đặt thật endpoint
        // + cổng RP vào gateway, rồi xác minh bằng fetchUDID (đường này tự gọi
        // tunnel_create_rppairing_with_options bên trong).
        // Sai cổng RP hoặc RSD không nghe -> fetchUDID lỗi -> .pairingFailed.
        Minimuxer.shared.gateway.setDeviceEndpointIp(endpointIP)
        Minimuxer.shared.set(MinimuxerParams(remotePairingPort: remotePairingPort))
        tunnelPeerIP.set(endpointIP)
        try ensureRPConnection()
    }

    func lockdownConnectRSD() throws {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: DeviceGatewayAPI.getLockdownValue(key:) —
        // bên trong tự gọi lockdownd_connect_rsd + lockdownd_get_value, nên
        // gọi nó với "UniqueDeviceID" là phép thử kết nối RSD thật.
        do {
            let udid = try NVDBlockingBridge.run {
                try await Minimuxer.shared.gateway.getLockdownValue(key: "UniqueDeviceID")
            }
            if !udid.isEmpty { cachedUDID.set(udid) }
        } catch {
            log.log(.tunnel, "lockdownConnectRSD (getLockdownValue) lỗi: \(error)")
            throw NVDUDIDError.lockdownFailed(code: -1, message: "\(error)")
        }
    }

    func lockdownGetValue(key: String) throws -> String? {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: DeviceGatewayAPI.getLockdownValue(key:).
        if key == "UniqueDeviceID", let cached = cachedUDID.get() {
            return cached
        }
        do {
            let value = try NVDBlockingBridge.run {
                try await Minimuxer.shared.gateway.getLockdownValue(key: key)
            }
            if key == "UniqueDeviceID" { cachedUDID.set(value) }
            return value
        } catch {
            log.log(.tunnel, "lockdownGetValue(\(key)) lỗi: \(error)")
            throw NVDUDIDError.lockdownFailed(code: -1, message: "\(error)")
        }
    }

    func reloadPairingFile(from url: URL) throws {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: MinimuxerAPI.reinitializePairingData(pairingFile:)
        // nhận NỘI DUNG tệp. Nó đòi start() trước (lastDocsPath); nếu chưa start
        // thì rơi xuống core.start trực tiếp. Lỗi PHẢI throw ra để hiện cho
        // người dùng, không nuốt lặng.
        guard let content = try? String(contentsOf: url, encoding: .utf8),
              !content.isEmpty else {
            throw NVDUDIDError.pairingFailed(code: -1)
        }
        do {
            try NVDBlockingBridge.run {
                try await Minimuxer.shared.core.reinitializePairingData(pairingFile: content)
            }
        } catch {
            log.log(.pairing,
                "reloadPairingFile: reinitializePairingData lỗi (\(error)), thử core.start trực tiếp")
            let docs = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            do {
                try NVDBlockingBridge.run {
                    try await Minimuxer.shared.core.start(
                        pairingFile: content, mountPath: docs.absoluteString, preferred: nil)
                }
            } catch {
                log.log(.pairing, "reloadPairingFile: core.start cũng lỗi: \(error)")
                throw NVDUDIDError.pairingFailed(code: -1)
            }
        }
        pairingFileURLValue.set(url)
        cachedUDID.set(nil)
    }
}

#else

/// Chưa nối minimuxer (skeleton / VM Linux): không có gateway thật.
/// DeviceService nhận gateway = nil và trả lỗi .gatewayNotInitialized
/// phân biệt được — app vẫn mở, vẫn xem log, không crash.
enum NVDMinimuxerGatewayAdapter {
    static func makeIfAvailable() -> NVDMinimuxerGateway? { nil }
}

#endif
