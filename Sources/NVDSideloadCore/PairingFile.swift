import Foundation

/// Parse tệp ghép nối — chỉ đọc plist, không dùng KVC.
/// Hai loại tệp:
/// - Lockdown (.mobiledevicepairing / pairingFile.plist): CÓ key UDID/UniqueDeviceID.
/// - Remote Pairing (.rppairing, do tự ghép đôi iOS 27 tạo): KHÔNG có key UDID,
///   chỉ có `identifier` dạng UUID — TUYỆT ĐỐI không dùng identifier làm UDID
///   (bài học 1.2 build 3; chẩn đoán §30).
public enum NVDPairingFile {
    public enum FileKind: Equatable {
        case lockdown
        case remotePairing
        case unknown
    }

    public struct Parsed: Equatable {
        public let kind: FileKind
        /// UDID thật nếu tệp có key UDID/UniqueDeviceID, nil với tệp RP.
        public let udid: String?
        /// Identifier của tệp RP (UUID) — chỉ để đối chiếu, không phải UDID.
        public let identifier: String?
    }

    public static func parse(data: Data) -> Parsed? {
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil),
            let dict = plist as? [String: Any] else { return nil }

        let udid = (dict["UDID"] as? String)
            ?? (dict["UniqueDeviceID"] as? String)
        let identifier = dict["identifier"] as? String
            ?? (dict["Identifier"] as? String)

        // Tệp RP nhận biết qua cặp khóa private_key/public_key + identifier,
        // không có UDID; tệp Lockdown có UDID + EscrowBag/HostCertificate.
        let isRP = udid == nil && identifier != nil
            && (dict["private_key"] != nil || dict["public_key"] != nil)
        let kind: FileKind
        if udid != nil {
            kind = .lockdown
        } else if isRP {
            kind = .remotePairing
        } else {
            kind = .unknown
        }
        // Chỉ chấp nhận UDID đúng định dạng thật.
        let validUDID = udid.flatMap { NVDUDID.isRealUDID($0) ? $0 : nil }
        return Parsed(kind: kind, udid: validUDID, identifier: identifier)
    }

    public static func parseFile(at url: URL) -> Parsed? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data: data)
    }
}
