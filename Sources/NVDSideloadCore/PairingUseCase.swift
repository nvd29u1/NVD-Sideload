import Foundation

/// Session ghép đôi tự động iOS 27 — protocol để nối minimuxer pairing stack
/// ở bước nối dây trong Xcode (implementation thật: MinimuxerPairingSession, App/).
/// Luồng đã kiểm chứng 8/12: PairableHost Bonjour
/// `_remotepairing-pairable-host._tcp`, mã 6 số, timeout 180 giây.
public protocol NVDSelfPairingSession: AnyObject {
    /// Bắt đầu quảng bá PairableHost, báo mã 6 số qua onCode, chờ người dùng
    /// nhập mã trong Cài đặt. Trả về dữ liệu tệp RP (.rppairing) khi pair xong.
    /// Throw NVDPairingError (.timedOut / .userCancelled / .minimuxerNotLinked).
    func start(timeout: TimeInterval, onCode: @escaping (String) -> Void) async throws -> Data
    func cancel()
}

public enum NVDPairingError: Error, Equatable {
    /// Đang có session ghép đôi chạy — session guard từ chối session mới.
    case sessionAlreadyActive
    /// Hết 180 giây chờ nhập mã.
    case timedOut
    /// Người dùng hủy ghép đôi.
    case userCancelled
    /// minimuxer chưa nối (skeleton / chưa làm bước nối dây Xcode).
    case minimuxerNotLinked
    /// Tệp ghép nối không phải Lockdown hoặc không có UDID thật.
    case invalidPairingFile
    /// Nạp lại minimuxer sau khi pair thất bại — PHẢI hiện cho người dùng.
    case reloadFailed(reason: String)
    /// Không lưu được tệp ghép nối vào Documents.
    case saveFailed(reason: String)

    public var userMessage: String {
        switch self {
        case .sessionAlreadyActive:
            return "Đang ghép đôi — chờ phiên hiện tại xong rồi thử lại."
        case .timedOut:
            return "Hết 180 giây chờ nhập mã ghép đôi. Hãy thử lại."
        case .userCancelled:
            return "Đã hủy ghép đôi."
        case .minimuxerNotLinked:
            return "Chưa nối thư viện ghép đôi (minimuxer). Cần làm bước nối dây trong Xcode."
        case .invalidPairingFile:
            return "Tệp này không phải tệp ghép nối Lockdown có UDID thật. " +
                "Hãy chọn tệp .mobiledevicepairing từ máy tính."
        case .reloadFailed(let reason):
            return "Ghép đôi xong nhưng nạp lại kết nối thất bại: \(reason). " +
                "Hãy mở lại app rồi thử Kiểm tra kết nối."
        case .saveFailed(let reason):
            return "Không lưu được tệp ghép nối: \(reason)"
        }
    }
}

/// UseCase ghép đôi (M2): tự ghép đôi iOS 27 + nhập tệp Lockdown (iOS 26 trở xuống).
/// Lưu PairingFile_RemoteRP.plist vào Documents + nạp lại minimuxer ngay sau
/// khi pair thành công; lỗi nạp lại PHẢI hiện cho người dùng, không log lặng (§30 B).
public final class NVDPairingUseCase {
    /// Timeout chờ nhập mã 6 số — 180 giây (luồng đã kiểm chứng 8/12).
    public static let pairingTimeout: TimeInterval = 180
    /// Service Bonjour PairableHost (iOS 27 tự ghép đôi).
    public static let pairableHostServiceType = "_remotepairing-pairable-host._tcp."

    private let store: NVDPairingFileStore
    private let gateway: NVDMinimuxerGateway?
    private let log: NVDDiagnosticsLog
    private var activeSession: NVDSelfPairingSession?
    private var isRunning = false

    public init(
        store: NVDPairingFileStore = NVDPairingFileStore(),
        gateway: NVDMinimuxerGateway? = nil,
        log: NVDDiagnosticsLog = .shared
    ) {
        self.store = store
        self.gateway = gateway
        self.log = log
    }

    /// Tự ghép đôi iOS 27. Session guard: đang chạy thì từ chối session mới.
    public func startSelfPairing(
        session: NVDSelfPairingSession,
        onCode: @escaping (String) -> Void
    ) async throws {
        guard !isRunning else {
            log.log(.pairing, "Session guard: đã có phiên ghép đôi đang chạy, từ chối phiên mới")
            throw NVDPairingError.sessionAlreadyActive
        }
        isRunning = true
        defer { isRunning = false }
        activeSession = session
        defer { activeSession = nil }

        log.log(.pairing, "Bắt đầu tự ghép đôi iOS 27 (PairableHost, timeout 180 giây)")
        let data: Data
        do {
            data = try await session.start(timeout: Self.pairingTimeout, onCode: onCode)
        } catch let error as NVDPairingError {
            log.log(.pairing, "Tự ghép đôi thất bại: \(error.userMessage)")
            throw error
        }
        let url = try savePairingFile(data: data, kind: .remotePairing)
        try reloadGatewayOrThrow(url: url)
        NVDPairingState.markPaired()
        log.log(.pairing, "Tự ghép đôi xong, đã lưu PairingFile_RemoteRP.plist + nạp lại minimuxer")
    }

    public func cancelPairing() {
        activeSession?.cancel()
    }

    /// Nhập tệp ghép nối Lockdown qua Document Picker (iOS 26 trở xuống).
    /// Chỉ chấp nhận tệp Lockdown có UDID thật; tệp RP (không có UDID) bị từ chối.
    public func importLockdownFile(data: Data) throws {
        guard let parsed = NVDPairingFile.parse(data: data),
              parsed.kind == .lockdown, parsed.udid != nil else {
            log.log(.pairing, "Nhập tệp ghép nối: tệp không phải Lockdown có UDID thật — từ chối")
            throw NVDPairingError.invalidPairingFile
        }
        let url = try savePairingFile(data: data, kind: .lockdown)
        try reloadGatewayOrThrow(url: url)
        NVDPairingState.markPaired()
        log.log(.pairing, "Đã nhập tệp ghép nối Lockdown (có UDID thật)")
    }

    private func savePairingFile(data: Data, kind: NVDPairingFile.FileKind) throws -> URL {
        do {
            return try store.savePairingFile(data: data, kind: kind)
        } catch {
            log.log(.pairing, "Không lưu được tệp ghép nối: \(error)")
            throw NVDPairingError.saveFailed(reason: "\(error)")
        }
    }

    /// Nạp lại minimuxer sau khi có tệp mới — lỗi PHẢI hiện cho người dùng.
    private func reloadGatewayOrThrow(url: URL) throws {
        guard let gateway else { return }
        do {
            try gateway.reloadPairingFile(from: url)
        } catch {
            log.log(.pairing, "Nạp lại minimuxer sau khi pair thất bại (hiện cho người dùng): \(error)")
            throw NVDPairingError.reloadFailed(reason: "\(error)")
        }
    }
}
