import Foundation

/// Phương thức nhận mã 2FA của Apple.
public enum NVD2FAMethod: String, Equatable, CaseIterable {
    case trustedDevice
    case sms

    public var displayName: String {
        switch self {
        case .trustedDevice: return "Thiết bị tin cậy"
        case .sms: return "Tin nhắn SMS"
        }
    }
}

/// Lỗi đăng nhập — MỖI BƯỚC MỘT LỖI RIÊNG, không gộp (plan §3/M3).
/// Sai mật khẩu khác 2FA sai, khác Apple server lỗi, khác Anisette chết hết.
public enum NVDAuthError: Error, Equatable {
    /// Mật khẩu sai ở bước đăng nhập đầu.
    case wrongPassword
    /// Cần mã 2FA — kèm phương thức người dùng được chọn.
    case twoFactorRequired(methods: [NVD2FAMethod])
    /// Mã 2FA nhập sai.
    case wrongTwoFactorCode
    /// Máy chủ Apple trả lỗi (vd 503, hết phiên, bị khóa tạm).
    case appleServerError(message: String)
    /// Anisette chết hết cả 6 server — không lấy được dữ liệu Anisette.
    case anisetteUnavailable
    /// SideSign chưa nối dây trong Xcode — chưa gọi được auth thật.
    case authNotLinked
    case unknown(message: String)

    public var userMessage: String {
        switch self {
        case .wrongPassword:
            return "Mật khẩu Apple ID không đúng. Hãy kiểm tra lại mật khẩu."
        case .twoFactorRequired(let methods):
            let names = methods.map(\.displayName).joined(separator: ", ")
            return "Cần nhập mã xác minh hai yếu tố (\(names))."
        case .wrongTwoFactorCode:
            return "Mã xác minh không đúng. Hãy nhập lại mã mới nhất."
        case .appleServerError(let message):
            return "Máy chủ Apple báo lỗi: \(message). Hãy thử lại sau."
        case .anisetteUnavailable:
            return "Không lấy được dữ liệu Anisette (cả 6 server đều không trả lời). " +
                "Hãy kiểm tra mạng rồi thử lại."
        case .authNotLinked:
            return "Chưa nối thư viện đăng nhập (SideSign). Cần làm bước nối dây trong Xcode."
        case .unknown(let message):
            return "Đăng nhập thất bại: \(message)"
        }
    }
}

/// Dữ liệu Anisette lấy được từ 1 server — CHỈ để đăng nhập/ký, deviceID
/// chỉ hiển thị, KHÔNG BAO GIỜ dùng đăng ký thiết bị thay UDID thật (plan §4.1).
public struct NVDAnisetteData: Equatable {
    /// ID thiết bị do Anisette trả về (dạng UUID — không phải UDID thật).
    public let deviceID: String
    /// Server đã trả dữ liệu này (để log rõ server nào sống).
    public let serverURL: String

    public init(deviceID: String, serverURL: String) {
        self.deviceID = deviceID
        self.serverURL = serverURL
    }
}

/// Service lấy dữ liệu Anisette — implementation thật là SideSign adapter
/// (App/SideSignAuthAdapter.swift). Core chỉ giữ protocol + failover.
public protocol NVDAnisetteService: AnyObject {
    func fetchAnisetteData() async throws -> NVDAnisetteData
}

/// Failover Anisette tuần tự qua 6 server dự phòng (AnisetteConfig).
/// Thử từng server theo thứ tự, log từng server sống/chết, hết 6 server
/// mới throw `.allServersFailed` — không dừng ở server đầu tiên chết.
public final class NVDAnisetteFailover: NVDAnisetteService {
    public enum FailoverError: Error, Equatable {
        /// Đã thử hết server mà không server nào trả dữ liệu.
        case allServersFailed(serversTried: Int)

        public var userMessage: String {
            switch self {
            case .allServersFailed(let count):
                return "Anisette không trả lời sau khi thử \(count) server."
            }
        }
    }

    private let servers: [String]
    private let fetcher: (String) async throws -> NVDAnisetteData
    private let log: NVDDiagnosticsLog

    /// - Parameters:
    ///   - servers: Mặc định 6 server dự phòng trong NVDAnisetteConfig.
    ///   - fetcher: Hàm lấy dữ liệu Anisette từ 1 server (URL string).
    ///     Implementation thật do SideSign adapter cung cấp ở bước nối dây;
    ///     ở Core chỉ là điểm nối, KHÔNG bịa endpoint Anisette.
    public init(
        servers: [String] = NVDAnisetteConfig.fallbackServers,
        fetcher: @escaping (String) async throws -> NVDAnisetteData,
        log: NVDDiagnosticsLog = .shared
    ) {
        self.servers = servers
        self.fetcher = fetcher
        self.log = log
    }

    public func fetchAnisetteData() async throws -> NVDAnisetteData {
        var lastError: Error?
        for (index, server) in servers.enumerated() {
            log.log(.auth, "Anisette: thử server \(index + 1)/\(servers.count)")
            do {
                let data = try await fetcher(server)
                log.log(.auth, "Anisette: server \(index + 1)/\(servers.count) trả dữ liệu")
                return data
            } catch {
                lastError = error
                log.log(.auth, "Anisette: server \(index + 1)/\(servers.count) lỗi: \(error)")
            }
        }
        log.log(.auth, "Anisette: chết hết \(servers.count) server")
        _ = lastError
        throw FailoverError.allServersFailed(serversTried: servers.count)
    }
}

/// Service đăng nhập Apple ID — implementation thật là SideSign adapter
/// (App/SideSignAuthAdapter.swift). Core chỉ giữ protocol, KHÔNG bịa tên
/// symbol SideSign: adapter chưa nối thì throw `.authNotLinked`.
public protocol NVDAppleAuthService: AnyObject {
    /// Đăng nhập bằng email + mật khẩu + dữ liệu Anisette.
    /// Throw `.wrongPassword` / `.twoFactorRequired(methods:)` /
    /// `.appleServerError` — mỗi bước một lỗi riêng.
    func signIn(email: String, password: String,
                anisette: NVDAnisetteData) async throws -> NVDAppleAccount
    /// Gửi mã 2FA sau khi `signIn` báo `.twoFactorRequired`.
    /// Throw `.wrongTwoFactorCode` khi mã sai.
    func submitTwoFactorCode(_ code: String) async throws -> NVDAppleAccount
}

/// UseCase đăng nhập (M3): Anisette failover -> đăng nhập -> 2FA.
/// Trạng thái máy: idle -> signingIn -> awaitingTwoFactor -> signedIn.
/// Mọi lỗi ghi LogService với category [auth] TRƯỚC khi hiện UI.
public final class NVDSignInUseCase {
    public enum State {
        case idle
        case signingIn
        case awaitingTwoFactor(methods: [NVD2FAMethod])
        case signedIn(NVDAppleAccount)
    }

    private let authService: NVDAppleAuthService?
    private let anisetteService: NVDAnisetteService?
    private let log: NVDDiagnosticsLog

    public private(set) var state: State = .idle

    /// Phương thức 2FA đang chờ (khi state là `.awaitingTwoFactor`).
    public var pendingTwoFactorMethods: [NVD2FAMethod] {
        if case .awaitingTwoFactor(let methods) = state { return methods }
        return []
    }

    public init(
        authService: NVDAppleAuthService?,
        anisetteService: NVDAnisetteService?,
        log: NVDDiagnosticsLog = .shared
    ) {
        self.authService = authService
        self.anisetteService = anisetteService
        self.log = log
    }

    /// Bước 1: lấy Anisette (failover 6 server) rồi đăng nhập.
    /// Throw `.twoFactorRequired` khi Apple đòi mã — caller chuyển sang
    /// màn nhập mã, KHÔNG coi là đăng nhập thất bại.
    public func signIn(email: String, password: String) async throws -> NVDAppleAccount {
        state = .signingIn
        guard let authService else {
            log.log(.auth, "Đăng nhập: SideSign chưa nối dây")
            state = .idle
            throw NVDAuthError.authNotLinked
        }
        guard let anisetteService else {
            log.log(.auth, "Đăng nhập: không có Anisette service — Anisette chết hết")
            state = .idle
            throw NVDAuthError.anisetteUnavailable
        }
        let anisette: NVDAnisetteData
        do {
            anisette = try await anisetteService.fetchAnisetteData()
        } catch {
            log.log(.auth, "Đăng nhập: Anisette chết hết, chưa chạm tới Apple")
            state = .idle
            throw NVDAuthError.anisetteUnavailable
        }
        log.log(.auth, "Đăng nhập: đã có Anisette, gửi thông tin đăng nhập")
        do {
            let account = try await authService.signIn(
                email: email, password: password, anisette: anisette)
            state = .signedIn(account)
            log.log(.auth, "Đăng nhập thành công")
            return account
        } catch let error as NVDAuthError {
            switch error {
            case .twoFactorRequired(let methods):
                state = .awaitingTwoFactor(methods: methods)
                log.log(.auth, "Đăng nhập: Apple yêu cầu mã 2FA")
            default:
                state = .idle
                log.log(.auth, "Đăng nhập thất bại: \(error.userMessage)")
            }
            throw error
        }
    }

    /// Bước 2: gửi mã 2FA. Chỉ gọi khi state là `.awaitingTwoFactor`.
    public func submitTwoFactorCode(_ code: String) async throws -> NVDAppleAccount {
        guard let authService else {
            log.log(.auth, "2FA: SideSign chưa nối dây")
            throw NVDAuthError.authNotLinked
        }
        guard case .awaitingTwoFactor = state else {
            log.log(.auth, "2FA: gửi mã khi không ở trạng thái chờ 2FA")
            throw NVDAuthError.unknown(message: "Chưa tới bước nhập mã xác minh.")
        }
        log.log(.auth, "2FA: gửi mã xác minh")
        do {
            let account = try await authService.submitTwoFactorCode(code)
            state = .signedIn(account)
            log.log(.auth, "2FA thành công, đã đăng nhập")
            return account
        } catch let error as NVDAuthError {
            log.log(.auth, "2FA thất bại: \(error.userMessage)")
            throw error
        }
    }
}
