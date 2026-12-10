import Foundation

/// Đường mạng dùng để cài — Wi-Fi trước, Wi-Fi tắt thì 4G (4G mặc định bật,
/// không có công tắc, plan §4.4). Không có mục Gia hạn tự động trong app.
public enum NVDNetworkPath: Equatable {
    case wifi
    case cellular
}

/// Lỗi cài — tách khỏi lỗi ký (lỗi ký nằm trong `.signing`).
public enum NVDInstallError: Error, Equatable {
    case signing(NVDSigningError)
    /// minimuxer chưa nối dây trong Xcode.
    case installNotLinked
    /// Không có gateway cài (minimuxer chưa nối).
    case noInstallGateway
    case installFailed(message: String)
    /// Cài xong nhưng kiểm tra trạng thái installed thì app không có trên máy.
    case verificationFailed(bundleIdentifier: String)
    case unknown(message: String)

    public var userMessage: String {
        switch self {
        case .signing(let error):
            return error.userMessage
        case .installNotLinked:
            return "Chưa nối thư viện cài đặt (minimuxer). Cần làm bước nối dây trong Xcode."
        case .noInstallGateway:
            return "Chưa có đường cài tới máy. Hãy ghép đôi và bật LocalDevVPN rồi thử lại."
        case .installFailed(let message):
            return "Cài thất bại: \(message)"
        case .verificationFailed(let bundleID):
            return "Cài xong nhưng không thấy app \(bundleID) trên máy. " +
                "Hãy kiểm tra lại rồi thử cài lại."
        case .unknown(let message):
            return "Cài thất bại: \(message)"
        }
    }
}

/// Gateway cài app qua tunnel — implementation thật là minimuxer adapter
/// (App/MinimuxerInstallAdapter.swift). DeviceService (M2) là nơi duy nhất
/// nói chuyện với minimuxer về UDID/pairing; gateway này chỉ lo cài đặt.
public protocol NVDInstallGateway: AnyObject {
    /// Cài IPA đã ký qua tunnel tới máy.
    func installSignedIPA(at signedIPAURL: URL, bundleIdentifier: String) async throws
    /// Kiểm tra app có trên máy không sau khi cài (trạng thái installed).
    func isAppInstalled(bundleIdentifier: String) async throws -> Bool
}

/// UseCase ký + cài IPA (M4): đọc IPA -> ký bằng cert trên máy qua SideSign
/// -> cài qua minimuxer tunnel -> kiểm tra app đã cài.
/// Ghi log từng bước [sign]/[install] (category [sign] cho ký, [tunnel] cho
/// cài qua tunnel) TRƯỚC khi hiện UI. Tiến độ hiện bằng chữ theo từng bước,
/// KHÔNG phần trăm giả.
public final class NVDInstallUseCase {
    /// Bước tiến độ hiện bằng chữ trên UI.
    public enum Step: String, Equatable {
        case readingIPA
        case signing
        case installing
        case verifying
        case done

        public var label: String {
            switch self {
            case .readingIPA: return "Đang đọc thông tin IPA…"
            case .signing: return "Đang ký IPA…"
            case .installing: return "Đang cài lên máy…"
            case .verifying: return "Đang kiểm tra app đã cài…"
            case .done: return "Đã cài xong."
            }
        }
    }

    private let signing: NVDSigningService?
    private let installGateway: NVDInstallGateway?
    private let networkPath: () -> NVDNetworkPath
    private let remainingAppIDs: () -> Int
    private let knownBundleIdentifiers: () -> Set<String>
    private let log: NVDDiagnosticsLog

    /// - Parameters:
    ///   - remainingAppIDs: Số App ID còn lại trên cổng Apple (UseCase tự
    ///     trừ sau khi cài bundle mới — xem `remainingAppIDsAfterInstall`).
    ///   - knownBundleIdentifiers: Bundle ID đã đăng ký App ID rồi — cài lại
    ///     bundle này không tốn thêm App ID.
    public init(
        signing: NVDSigningService?,
        installGateway: NVDInstallGateway?,
        networkPath: @escaping () -> NVDNetworkPath = { .wifi },
        remainingAppIDs: @escaping () -> Int,
        knownBundleIdentifiers: @escaping () -> Set<String> = { [] },
        log: NVDDiagnosticsLog = .shared
    ) {
        self.signing = signing
        self.installGateway = installGateway
        self.networkPath = networkPath
        self.remainingAppIDs = remainingAppIDs
        self.knownBundleIdentifiers = knownBundleIdentifiers
        self.log = log
    }

    /// Cài bundle mới tốn 1 App ID, cài lại bundle đã có tốn 0.
    public func appIDsConsumed(bundleIdentifier: String) -> Int {
        knownBundleIdentifiers().contains(bundleIdentifier) ? 0 : 1
    }

    /// Số App ID còn lại sau khi cài bundle này (để hiện "Còn N App ID").
    public func remainingAppIDsAfterInstall(current: Int, bundleIdentifier: String) -> Int {
        max(0, current - appIDsConsumed(bundleIdentifier: bundleIdentifier))
    }

    /// Ký + cài 1 IPA. Trả về app đã cài (lưu vào NVDStore ở tầng App).
    /// Hạn chứng chỉ: tài khoản miễn phí 7 ngày, tài khoản trả phí 365 ngày
    /// (đã kiểm chứng: My Apps hiện 7 NGÀY với tài khoản miễn phí).
    public func signAndInstall(
        ipaURL: URL,
        certificate: NVDCertificateInfo?,
        account: NVDAppleAccount,
        teamID: String,
        udid: String,
        onStep: @escaping (Step, String) -> Void = { _, _ in }
    ) async throws -> NVDInstalledApp {
        // 1. Đọc IPA.
        onStep(.readingIPA, Step.readingIPA.label)
        guard let signing else {
            log.log(.sign, "Ký: SideSign chưa nối dây")
            throw NVDInstallError.signing(.signingNotLinked)
        }
        let info: NVDIPAInfo
        do {
            info = try signing.readIPAInfo(at: ipaURL)
        } catch let error as NVDSigningError {
            log.log(.sign, "Đọc IPA thất bại: \(error.userMessage)")
            throw NVDInstallError.signing(error)
        }
        log.log(.sign, "Đọc IPA: \(info.name) (\(info.bundleIdentifier)) \(info.version)")

        // 2. Kiểm tra cert + App ID TRƯỚC khi ký (lỗi nào ra lỗi đó).
        guard let certificate else {
            log.log(.sign, "Ký: thiếu chứng chỉ ký")
            throw NVDInstallError.signing(.noCertificate)
        }
        let remaining = remainingAppIDs()
        if remaining < appIDsConsumed(bundleIdentifier: info.bundleIdentifier) {
            log.log(.sign, "Ký: hết App ID (còn \(remaining))")
            throw NVDInstallError.signing(.appIDsExhausted(remaining: remaining))
        }

        // 3. Đường mạng: Wi-Fi trước, Wi-Fi tắt thì 4G (4G mặc định bật).
        switch networkPath() {
        case .wifi:
            log.log(.tunnel, "Cài qua Wi-Fi")
        case .cellular:
            log.log(.tunnel, "Wi-Fi tắt, cài qua 4G")
        }

        // 4. Ký.
        onStep(.signing, Step.signing.label)
        let signedURL: URL
        do {
            signedURL = try await signing.signIPA(
                at: ipaURL, certificate: certificate, account: account,
                teamID: teamID, udid: udid)
        } catch let error as NVDSigningError {
            log.log(.sign, "Ký thất bại: \(error.userMessage)")
            throw NVDInstallError.signing(error)
        }
        log.log(.sign, "Đã ký IPA bằng chứng chỉ trên máy")

        // 5. Cài qua tunnel.
        onStep(.installing, Step.installing.label)
        guard let installGateway else {
            log.log(.tunnel, "Cài: minimuxer chưa nối dây")
            throw NVDInstallError.noInstallGateway
        }
        do {
            try await installGateway.installSignedIPA(
                at: signedURL, bundleIdentifier: info.bundleIdentifier)
        } catch {
            log.log(.tunnel, "Cài thất bại: \(error)")
            throw NVDInstallError.installFailed(message: "\(error)")
        }
        log.log(.tunnel, "Đã gửi IPA đã ký qua tunnel")

        // 6. Kiểm tra app mở được hay không qua trạng thái installed.
        onStep(.verifying, Step.verifying.label)
        let installed: Bool
        do {
            installed = try await installGateway.isAppInstalled(
                bundleIdentifier: info.bundleIdentifier)
        } catch {
            log.log(.tunnel, "Kiểm tra trạng thái installed lỗi: \(error)")
            throw NVDInstallError.verificationFailed(bundleIdentifier: info.bundleIdentifier)
        }
        guard installed else {
            log.log(.tunnel, "Cài xong nhưng không thấy app trên máy")
            throw NVDInstallError.verificationFailed(bundleIdentifier: info.bundleIdentifier)
        }
        onStep(.done, Step.done.label)
        log.log(.sign, "Cài xong, app đã có trên máy")

        let days = account.isFreeAccount ? 7 : 365
        return NVDInstalledApp(
            name: info.name, bundleIdentifier: info.bundleIdentifier,
            version: info.version,
            expirationDate: Date().addingTimeInterval(TimeInterval(days * 86400)),
            signingAccountID: account.id, isActive: true)
    }
}
