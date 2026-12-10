import Foundation

/// Model dữ liệu mới của NVD Sideload 2.0 — tự thiết kế, KHÔNG copy model dữ liệu cũ.
/// M1 sẽ ánh xạ sang Core Data; ở M0 đây là struct thuần để test logic.

public struct NVDInstalledApp: Identifiable, Equatable {
    public let id: UUID
    public var name: String
    public var bundleIdentifier: String
    public var version: String
    public var expirationDate: Date?
    public var signingAccountID: UUID?
    public var isActive: Bool

    public init(id: UUID = UUID(), name: String, bundleIdentifier: String,
                version: String, expirationDate: Date? = nil,
                signingAccountID: UUID? = nil, isActive: Bool = true) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.expirationDate = expirationDate
        self.signingAccountID = signingAccountID
        self.isActive = isActive
    }

    /// Hết hạn hiển thị: app TrollStore/permasigned có expirationDate xa (.distantFuture)
    /// thì không bao giờ tính là hết hạn (bài học build 4 dãy 1.0).
    public var isExpiredForDisplay: Bool {
        guard let expirationDate else { return false }
        if expirationDate.timeIntervalSinceNow > 365 * 24 * 3600 { return false }
        return expirationDate < Date()
    }

    public var daysUntilExpiry: Int? {
        guard let expirationDate else { return nil }
        return Int(expirationDate.timeIntervalSinceNow / 86400)
    }
}

public struct NVDAppleAccount: Identifiable, Equatable {
    public let id: UUID
    public var name: String
    public var email: String
    public var teamID: String
    public var isFreeAccount: Bool

    public init(id: UUID = UUID(), name: String, email: String,
                teamID: String, isFreeAccount: Bool = true) {
        self.id = id
        self.name = name
        self.email = email
        self.teamID = teamID
        self.isFreeAccount = isFreeAccount
    }
}

public struct NVDCertificateInfo: Identifiable, Equatable {
    public let id: UUID
    public var name: String
    public var serialNumber: String
    public var expirationDate: Date
    public var hasPrivateKeyOnDevice: Bool
    public var isRunningAppCertificate: Bool

    public init(id: UUID = UUID(), name: String, serialNumber: String,
                expirationDate: Date, hasPrivateKeyOnDevice: Bool,
                isRunningAppCertificate: Bool = false) {
        self.id = id
        self.name = name
        self.serialNumber = serialNumber
        self.expirationDate = expirationDate
        self.hasPrivateKeyOnDevice = hasPrivateKeyOnDevice
        self.isRunningAppCertificate = isRunningAppCertificate
    }

    /// Tên cert do app tạo dùng tiền tố "NVD Sideload" (build 10 đã sửa đúng).
    public static func newCertificateName(deviceName: String) -> String {
        "NVD Sideload - \(deviceName)"
    }
}
