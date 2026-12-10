import Foundation

/// Thông tin IPA đọc từ Info.plist trong IPA — dùng để hiện trước khi ký/cài.
public struct NVDIPAInfo: Equatable {
    public let name: String
    public let bundleIdentifier: String
    public let version: String
    public let buildVersion: String?

    public init(name: String, bundleIdentifier: String,
                version: String, buildVersion: String? = nil) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.buildVersion = buildVersion
    }

    /// Parse Info.plist (dữ liệu plist đã giải nén từ IPA) — không cần ZIP ở đây:
    /// việc giải nén IPA là việc của adapter (ZIPFoundation qua SideSign).
    /// Cần CFBundleIdentifier + CFBundleShortVersionString, tên lấy
    /// CFBundleDisplayName rồi tới CFBundleName.
    public static func parseInfoPlist(_ data: Data) throws -> NVDIPAInfo {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data, format: nil) as? [String: Any] else {
            throw NVDSigningError.invalidIPA(message: "Không đọc được Info.plist trong IPA.")
        }
        guard let bundleID = plist["CFBundleIdentifier"] as? String, !bundleID.isEmpty else {
            throw NVDSigningError.invalidIPA(message: "IPA thiếu CFBundleIdentifier.")
        }
        guard let version = plist["CFBundleShortVersionString"] as? String, !version.isEmpty else {
            throw NVDSigningError.invalidIPA(message: "IPA thiếu CFBundleShortVersionString.")
        }
        let name = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? bundleID
        return NVDIPAInfo(
            name: name, bundleIdentifier: bundleID, version: version,
            buildVersion: plist["CFBundleVersion"] as? String)
    }
}

/// Lỗi ký — mỗi trường hợp một lỗi riêng (M4).
public enum NVDSigningError: Error, Equatable {
    /// Không có chứng chỉ nào dùng được trên máy.
    case noCertificate
    /// Hết App ID trên cổng Apple (tài khoản miễn phí giới hạn App ID).
    case appIDsExhausted(remaining: Int)
    /// Provisioning profile lỗi (vd hết hạn, sai team, sai bundle).
    case provisioningFailed(message: String)
    /// Tệp IPA lỗi (không đọc được, thiếu Info.plist, thiếu bundle ID).
    case invalidIPA(message: String)
    /// SideSign chưa nối dây trong Xcode.
    case signingNotLinked
    case signingFailed(message: String)

    public var userMessage: String {
        switch self {
        case .noCertificate:
            return "Thiếu chứng chỉ ký. Hãy tạo chứng chỉ mới ở mục Chứng chỉ."
        case .appIDsExhausted(let remaining):
            return "Đã hết App ID (còn \(remaining)). Hãy xóa app/bundle không dùng " +
                "trên cổng Apple rồi thử lại."
        case .provisioningFailed(let message):
            return "Provisioning lỗi: \(message)"
        case .invalidIPA(let message):
            return "Tệp IPA lỗi: \(message)"
        case .signingNotLinked:
            return "Chưa nối thư viện ký (SideSign). Cần làm bước nối dây trong Xcode."
        case .signingFailed(let message):
            return "Ký thất bại: \(message)"
        }
    }
}

/// Service ký IPA — implementation thật là SideSign adapter
/// (App/SideSignAuthAdapter.swift). Core chỉ giữ protocol, KHÔNG bịa tên
/// symbol SideSign: adapter chưa nối thì throw `.signingNotLinked`.
public protocol NVDSigningService: AnyObject {
    /// Đọc thông tin IPA (tên/bundle/version) để hiện trước khi ký.
    func readIPAInfo(at ipaURL: URL) throws -> NVDIPAInfo
    /// Ký IPA bằng cert trên máy. Trả về URL của IPA đã ký.
    /// Throw `.noCertificate` / `.appIDsExhausted` / `.provisioningFailed` /
    /// `.invalidIPA` — mỗi lỗi một case riêng.
    func signIPA(at ipaURL: URL, certificate: NVDCertificateInfo,
                 account: NVDAppleAccount, teamID: String,
                 udid: String) async throws -> URL
}
