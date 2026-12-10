import Foundation

/// Loại tài khoản Apple ID — khớp giá trị `TeamType` của SideSign
/// (Dependencies/SideSign/Sources/Models/Team.swift trong source cũ):
/// unknown = 0, organization = 1, individual = 2, free = 3.
/// Model mới lưu số Int16 này, không lưu chuỗi "Free"/"Paid".
public enum NVDAccountType: Int16, CaseIterable {
    case unknown = 0
    case organization = 1
    case individual = 2
    case free = 3

    public var isFree: Bool { self == .free }

    public var displayName: String {
        switch self {
        case .free: return "Tài khoản miễn phí"
        case .individual: return "Nhà phát triển cá nhân"
        case .organization: return "Tổ chức"
        case .unknown: return "Không rõ"
        }
    }
}

public extension NVDAppleAccount {
    /// Email che khi hiển thị/log — KHÔNG bao giờ ghi email thật vào log xuất ra.
    /// "test1@example.com" -> "ku***@gmail.com".
    var maskedEmail: String {
        let parts = email.split(separator: "@", maxSplits: 1)
        guard parts.count == 2 else { return "***" }
        let local = String(parts[0])
        let domain = String(parts[1])
        let head = String(local.prefix(2))
        return "\(head)***@\(domain)"
    }
}

/// Định danh store mới — dùng chung cho cả phần không cần Core Data
/// (vd: `LegacyStoreLocator` phải tìm được DB cũ ngay cả khi Core Data
/// không có mặt). App Group giữ nguyên để cài đè bản 1.2 không mất dữ liệu.
public enum NVDStoreIdentity {
    public static let appGroupIdentifier = "group.com.NVD.sideload"
    public static let storeFileName = "NVD.sqlite"
}

#if canImport(CoreData)
import CoreData

/// Model Core Data mới của NVD Sideload 2.0 — tự thiết kế, KHÔNG copy model cũ.
/// Model được dựng bằng code (programmatic) để test được bằng in-memory store
/// trên SwiftPM/macOS/Linux mà không cần Xcode biên dịch .momd.
/// Bản song sinh `App/NVD.xcdatamodeld` (XML viết tay) có cùng 3 entity +
/// cùng thuộc tính — giữ đồng bộ bằng tay, ghi chú ở đầu file đó.
///
/// 3 entity:
/// - NVDInstalledApp: app đã cài (bundleID, tên, version, teamID, hạn, ngày
///   gia hạn, đường dẫn IPA đã lưu).
/// - NVDAppleAccount: tài khoản Apple ID (email, tên hiển thị, teamID, loại,
///   tài khoản mặc định).
/// - NVDCertificate: chứng chỉ ký (tên, serial, hạn, có khóa riêng trên máy).
///
/// KHÔNG có entity chứng chỉ trong DB cũ (chỉ có `certificateSerialNumber`
/// trên InstalledApp) nên chứng chỉ KHÔNG import từ DB cũ — lấy từ portal ở M3.
public enum NVDStoreModel {
    public static func buildModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()
        model.entities = [
            installedAppEntity(),
            appleAccountEntity(),
            certificateEntity(),
        ]
        return model
    }

    // MARK: - Thuộc tính dùng chung

    private static func attribute(_ name: String, _ type: NSAttributeType,
                                  optional: Bool = true,
                                  defaultValue: Any? = nil) -> NSAttributeDescription {
        let attr = NSAttributeDescription()
        attr.name = name
        attr.attributeType = type
        attr.isOptional = optional
        if let defaultValue { attr.defaultValue = defaultValue }
        return attr
    }

    // MARK: - NVDInstalledApp

    static func installedAppEntity() -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = "NVDInstalledApp"
        entity.managedObjectClassName = NSStringFromClass(NVDInstalledAppEntity.self)
        entity.attributes = [
            attribute("id", .UUIDAttributeType, optional: false),
            attribute("name", .stringAttributeType, optional: false),
            attribute("bundleIdentifier", .stringAttributeType, optional: false),
            attribute("originalBundleIdentifier", .stringAttributeType),
            attribute("version", .stringAttributeType, optional: false),
            attribute("buildVersion", .stringAttributeType),
            attribute("teamID", .stringAttributeType),
            attribute("expirationDate", .dateAttributeType),
            attribute("refreshedDate", .dateAttributeType),
            // Đường dẫn tuyệt đối tới IPA đã lưu (thường là .../Apps/<bundleID>/Refreshed.ipa).
            attribute("storedIPAURL", .stringAttributeType),
            attribute("isActive", .booleanAttributeType, optional: false, defaultValue: true),
            attribute("signingAccountID", .UUIDAttributeType),
        ]
        return entity
    }

    // MARK: - NVDAppleAccount

    static func appleAccountEntity() -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = "NVDAppleAccount"
        entity.managedObjectClassName = NSStringFromClass(NVDAppleAccountEntity.self)
        entity.attributes = [
            attribute("id", .UUIDAttributeType, optional: false),
            attribute("email", .stringAttributeType, optional: false),
            attribute("displayName", .stringAttributeType, optional: false),
            attribute("teamID", .stringAttributeType),
            // NVDAccountType.rawValue (Int16): 0 unknown, 1 organization, 2 individual, 3 free.
            attribute("accountType", .integer16AttributeType, optional: false,
                      defaultValue: NVDAccountType.free.rawValue),
            attribute("isDefault", .booleanAttributeType, optional: false, defaultValue: false),
        ]
        return entity
    }

    // MARK: - NVDCertificate

    static func certificateEntity() -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = "NVDCertificate"
        entity.managedObjectClassName = NSStringFromClass(NVDCertificateEntity.self)
        entity.attributes = [
            attribute("id", .UUIDAttributeType, optional: false),
            attribute("name", .stringAttributeType, optional: false),
            attribute("serialNumber", .stringAttributeType, optional: false),
            attribute("expirationDate", .dateAttributeType, optional: false),
            attribute("hasPrivateKeyOnDevice", .booleanAttributeType, optional: false,
                      defaultValue: false),
            attribute("isRunningAppCertificate", .booleanAttributeType, optional: false,
                      defaultValue: false),
        ]
        return entity
    }
}

// MARK: - NSManagedObject subclasses (tên class có hậu tố Entity để không
// đụng struct cùng tên ở Models.swift: NVDInstalledApp / NVDAppleAccount /
// NVDCertificateInfo).

@objc(NVDInstalledAppEntity)
public final class NVDInstalledAppEntity: NSManagedObject {
    @NSManaged public var id: UUID
    @NSManaged public var name: String
    @NSManaged public var bundleIdentifier: String
    @NSManaged public var originalBundleIdentifier: String?
    @NSManaged public var version: String
    @NSManaged public var buildVersion: String?
    @NSManaged public var teamID: String?
    @NSManaged public var expirationDate: Date?
    @NSManaged public var refreshedDate: Date?
    @NSManaged public var storedIPAURL: String?
    @NSManaged public var isActive: Bool
    @NSManaged public var signingAccountID: UUID?

    @nonobjc public class func fetchRequest() -> NSFetchRequest<NVDInstalledAppEntity> {
        NSFetchRequest<NVDInstalledAppEntity>(entityName: "NVDInstalledApp")
    }

    /// Đổi sang struct M0 (dùng cho UI/logic). Các trường chỉ có ở entity
    /// (teamID, refreshedDate, storedIPAURL) không có trong struct M0.
    public func toModel() -> NVDInstalledApp {
        NVDInstalledApp(id: id, name: name, bundleIdentifier: bundleIdentifier,
                        version: version, expirationDate: expirationDate,
                        signingAccountID: signingAccountID, isActive: isActive)
    }
}

@objc(NVDAppleAccountEntity)
public final class NVDAppleAccountEntity: NSManagedObject {
    @NSManaged public var id: UUID
    @NSManaged public var email: String
    @NSManaged public var displayName: String
    @NSManaged public var teamID: String?
    @NSManaged public var accountType: Int16
    @NSManaged public var isDefault: Bool

    @nonobjc public class func fetchRequest() -> NSFetchRequest<NVDAppleAccountEntity> {
        NSFetchRequest<NVDAppleAccountEntity>(entityName: "NVDAppleAccount")
    }

    public var type: NVDAccountType {
        get { NVDAccountType(rawValue: accountType) ?? .unknown }
        set { accountType = newValue.rawValue }
    }

    public func toModel() -> NVDAppleAccount {
        NVDAppleAccount(id: id, name: displayName, email: email,
                        teamID: teamID ?? "", isFreeAccount: type.isFree)
    }
}

@objc(NVDCertificateEntity)
public final class NVDCertificateEntity: NSManagedObject {
    @NSManaged public var id: UUID
    @NSManaged public var name: String
    @NSManaged public var serialNumber: String
    @NSManaged public var expirationDate: Date
    @NSManaged public var hasPrivateKeyOnDevice: Bool
    @NSManaged public var isRunningAppCertificate: Bool

    @nonobjc public class func fetchRequest() -> NSFetchRequest<NVDCertificateEntity> {
        NSFetchRequest<NVDCertificateEntity>(entityName: "NVDCertificate")
    }

    public func toModel() -> NVDCertificateInfo {
        NVDCertificateInfo(id: id, name: name, serialNumber: serialNumber,
                           expirationDate: expirationDate,
                           hasPrivateKeyOnDevice: hasPrivateKeyOnDevice,
                           isRunningAppCertificate: isRunningAppCertificate)
    }
}
#endif
