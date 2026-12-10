import Foundation

/// Lỗi chứng chỉ — mỗi trường hợp một lỗi riêng (plan §4.5/M3).
public enum NVDCertificateError: Error, Equatable {
    /// SideSign chưa nối dây trong Xcode.
    case certificatesNotLinked
    /// Đã hết slot chứng chỉ trên cổng Apple. LƯU Ý ĐÃ BIẾT: yêu cầu chứng chỉ
    /// đang chờ xử lý (pending request) KHÔNG liệt kê được — gặp lỗi này
    /// có thể là do 1 pending request đang chiếm slot, không phải do cert
    /// đang hiện trong danh sách.
    case maximumCertificatesReached
    /// Cert đang chạy app này — KHÔNG được thu hồi (thu hồi là app chết).
    case cannotRevokeRunningAppCertificate
    /// Không còn chứng chỉ nào dùng được để ký.
    case noUsableCertificate
    case portalError(message: String)

    public var userMessage: String {
        switch self {
        case .certificatesNotLinked:
            return "Chưa nối thư viện chứng chỉ (SideSign). Cần làm bước nối dây trong Xcode."
        case .maximumCertificatesReached:
            return "Đã hết số chứng chỉ được tạo. Lưu ý: yêu cầu chứng chỉ đang " +
                "chờ xử lý không liệt kê được trong danh sách — có thể 1 yêu cầu " +
                "đang chờ đang chiếm slot. Hãy chờ hoặc kiểm tra trên cổng Apple."
        case .cannotRevokeRunningAppCertificate:
            return "Không thu hồi được chứng chỉ đang chạy app này — thu hồi là app " +
                "đang mở sẽ chết. Hãy cài lại app bằng chứng chỉ khác trước."
        case .noUsableCertificate:
            return "Không có chứng chỉ nào dùng được để ký. Hãy tạo chứng chỉ mới."
        case .portalError(let message):
            return "Cổng Apple báo lỗi: \(message)"
        }
    }
}

/// Chứng chỉ đang dùng để ký — lưu bền serial vào UserDefaults.
/// Cert mới tạo xong được đặt làm active ngay.
public enum NVDActiveCertificate {
    static let activeSerialDefaultsKey = "NVD.ActiveCertificateSerial.v1"

    public static func activeSerialNumber() -> String? {
        UserDefaults.standard.string(forKey: activeSerialDefaultsKey)
    }

    public static func setActive(serialNumber: String) {
        UserDefaults.standard.set(serialNumber, forKey: activeSerialDefaultsKey)
    }

    public static func clear() {
        UserDefaults.standard.removeObject(forKey: activeSerialDefaultsKey)
    }

    public static func isActive(_ cert: NVDCertificateInfo) -> Bool {
        activeSerialNumber() == cert.serialNumber
    }
}

/// Service chứng chỉ qua cổng Apple — implementation thật là SideSign adapter
/// (App/SideSignAuthAdapter.swift). Core chỉ giữ protocol, KHÔNG bịa tên
/// symbol SideSign: adapter chưa nối thì throw `.certificatesNotLinked`.
public protocol NVDCertificatesService: AnyObject {
    /// Liệt kê cert iOS Development: tên, serial, hạn, có khóa riêng trên máy không.
    func listCertificates(account: NVDAppleAccount) async throws -> [NVDCertificateInfo]
    /// Tạo cert mới tên "NVD Sideload - <tên máy>" (dùng
    /// `NVDCertificateInfo.newCertificateName(deviceName:)`).
    func createCertificate(account: NVDAppleAccount,
                           deviceName: String) async throws -> NVDCertificateInfo
    /// Thu hồi 1 cert. Adapter KHÔNG tự chặn cert đang chạy app — UseCase
    /// chặn trước khi gọi tới đây.
    func revokeCertificate(_ certificate: NVDCertificateInfo,
                           account: NVDAppleAccount) async throws
}

/// UseCase chứng chỉ (M3): liệt kê / tạo / thu hồi, chặn thu hồi cert đang
/// chạy app, đặt cert mới làm active, báo rõ pending request khi hết slot.
/// Mọi lỗi ghi LogService với category [auth] TRƯỚC khi hiện UI.
public final class NVDCertificatesUseCase {
    private let service: NVDCertificatesService?
    private let log: NVDDiagnosticsLog

    public init(service: NVDCertificatesService?, log: NVDDiagnosticsLog = .shared) {
        self.service = service
        self.log = log
    }

    /// Cert này có thu hồi được không — chỉ cert đang chạy app là không.
    public static func canRevoke(_ cert: NVDCertificateInfo) -> Bool {
        !cert.isRunningAppCertificate
    }

    /// Lý do khóa nút Thu hồi — hiện ngay dưới nút để người dùng hiểu.
    public static func revokeDisabledReason(_ cert: NVDCertificateInfo) -> String? {
        cert.isRunningAppCertificate
            ? "Đang chạy app này nên không thu hồi được."
            : nil
    }

    public func listCertificates(account: NVDAppleAccount) async throws -> [NVDCertificateInfo] {
        guard let service else {
            log.log(.auth, "Chứng chỉ: SideSign chưa nối dây")
            throw NVDCertificateError.certificatesNotLinked
        }
        log.log(.auth, "Chứng chỉ: liệt kê chứng chỉ trên cổng Apple")
        do {
            let certs = try await service.listCertificates(account: account)
            log.log(.auth, "Chứng chỉ: lấy được \(certs.count) chứng chỉ")
            return certs
        } catch let error as NVDCertificateError {
            log.log(.auth, "Chứng chỉ: liệt kê thất bại: \(error.userMessage)")
            throw error
        }
    }

    /// Tạo cert mới tên "NVD Sideload - <tên máy>", đặt làm active ngay.
    /// Lỗi "Maximum number of certificates reached" từ cổng được dịch thành
    /// `.maximumCertificatesReached` kèm ghi chú pending request không liệt
    /// kê được (giới hạn đã biết, plan §4.5).
    public func createCertificate(account: NVDAppleAccount,
                                  deviceName: String) async throws -> NVDCertificateInfo {
        guard let service else {
            log.log(.auth, "Chứng chỉ: SideSign chưa nối dây")
            throw NVDCertificateError.certificatesNotLinked
        }
        let name = NVDCertificateInfo.newCertificateName(deviceName: deviceName)
        log.log(.auth, "Chứng chỉ: tạo chứng chỉ mới")
        do {
            let cert = try await service.createCertificate(account: account, deviceName: deviceName)
            NVDActiveCertificate.setActive(serialNumber: cert.serialNumber)
            log.log(.auth, "Chứng chỉ: đã tạo cert mới, đặt làm active")
            _ = name
            return cert
        } catch let error as NVDCertificateError {
            log.log(.auth, "Chứng chỉ: tạo thất bại: \(error.userMessage)")
            throw error
        } catch {
            // Dịch lỗi cổng dạng text "Maximum number of certificates reached".
            if "\(error)".localizedCaseInsensitiveContains("Maximum number of certificates") {
                log.log(.auth, "Chứng chỉ: hết slot — có thể do pending request đang chiếm slot")
                throw NVDCertificateError.maximumCertificatesReached
            }
            log.log(.auth, "Chứng chỉ: tạo thất bại: \(error)")
            throw NVDCertificateError.portalError(message: "\(error)")
        }
    }

    /// Thu hồi 1 cert — CHẶN NGAY cert đang chạy app, không gọi xuống portal.
    public func revokeCertificate(_ cert: NVDCertificateInfo,
                                  account: NVDAppleAccount) async throws {
        guard Self.canRevoke(cert) else {
            log.log(.auth, "Chứng chỉ: chặn thu hồi cert đang chạy app")
            throw NVDCertificateError.cannotRevokeRunningAppCertificate
        }
        guard let service else {
            log.log(.auth, "Chứng chỉ: SideSign chưa nối dây")
            throw NVDCertificateError.certificatesNotLinked
        }
        log.log(.auth, "Chứng chỉ: thu hồi chứng chỉ")
        do {
            try await service.revokeCertificate(cert, account: account)
            if NVDActiveCertificate.isActive(cert) { NVDActiveCertificate.clear() }
            log.log(.auth, "Chứng chỉ: đã thu hồi")
        } catch let error as NVDCertificateError {
            log.log(.auth, "Chứng chỉ: thu hồi thất bại: \(error.userMessage)")
            throw error
        }
    }
}
