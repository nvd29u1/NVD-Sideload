import Foundation

/// Cấu hình Anisette — giữ theo lệnh anh Dũng 20:26 9/12.
/// Tự động = jcoxson; header client-info bắt buộc "Mac OS X;" (không bao giờ "macOS;"
/// — GSA edge trả 503). Tên/URL Anisette được giữ trong code vì đây là dịch vụ,
/// không phải thương hiệu của app cũ.
public enum NVDAnisetteConfig {
    public static let defaultServer = "https://mac-ani.jkcoxson.com"

    public static let fallbackServers: [String] = [
        "https://mac-ani.jkcoxson.com",
        "https://ani.jkcoxson.com",
        "https://anisette.lillq.me",
        "https://new.ani.sidestore.io",
        "https://ani.npeg.us",
        "https://ani.sidestore.io"
    ]

    /// Header client-info bắt buộc cho Anisette/GS.
    public static let clientInfoHeader = "Mac OS X;"

    public static func isValidServerURL(_ string: String) -> Bool {
        guard let url = URL(string: string) else { return false }
        return url.scheme == "https" && url.host != nil
    }
}
