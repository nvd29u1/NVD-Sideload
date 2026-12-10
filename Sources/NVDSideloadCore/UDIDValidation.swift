import Foundation

/// Định dạng UDID thật — giữ nguyên quy tắc đã chốt ở 1.2 build 3:
/// 40 ký tự hex, HOẶC 8 hex + "-" + 16 hex (máy chính: 12345678-1234567890ABCDEF).
/// UUID (8-4-4-4-12, vd mã Anisette) KHÔNG phải UDID thật — phải từ chối.
public enum NVDUDID {
    public static func isRealUDID(_ value: String) -> Bool {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.count == 40, v.allSatisfy(\.isHexDigit) { return true }
        let parts = v.split(separator: "-")
        if parts.count == 2, parts[0].count == 8, parts[1].count == 16,
           parts.joined().allSatisfy(\.isHexDigit) { return true }
        return false
    }

    public static func isUUID(_ value: String) -> Bool {
        UUID(uuidString: value) != nil
    }
}

/// Lỗi lấy UDID — tách từng điểm gãy (NOTES §30 C), KHÔNG gộp thành lỗi VPN.
public enum NVDUDIDError: Error, Equatable {
    /// (a) Gateway minimuxer chưa khởi tạo / pairingFile nil trong gateway.
    case gatewayNotInitialized
    /// (b) deviceEndpointIp nil — endpoint chưa được đặt hoặc đã bị xóa.
    case endpointUnavailable
    /// (c) tunnel_create_rppairing lỗi — sai cổng RP hoặc RSD không nghe.
    case pairingFailed(code: Int)
    /// (d) lockdownd_connect_rsd / lockdownd_get_value lỗi.
    case lockdownFailed(code: Int, message: String)
    /// (e) isReady lỗi ở cổng kiểm tra trước, fetchUDID không tới được.
    case readinessCheckFailed(reason: String)
    /// Bonjour _remotepairing._tcp. không tìm được cổng RP/RSD — không mò cổng.
    case pairingPortNotFound
    /// Chưa có nguồn UDID thật nào (MobileGestalt nil, không có tệp, tunnel lỗi).
    case noRealUDIDAvailable

    public var userMessage: String {
        switch self {
        case .gatewayNotInitialized:
            return "Chưa khởi tạo kết nối tới máy. Hãy ghép đôi lại rồi thử lại."
        case .endpointUnavailable:
            return "Chưa tìm được đường tới máy. Hãy bật LocalDevVPN rồi thử lại."
        case .pairingFailed(let code):
            return "Ghép nối qua tunnel thất bại (mã \(code)). Hãy ghép đôi lại."
        case .lockdownFailed(let code, _):
            return "Máy từ chối kết nối lockdown (mã \(code)). Hãy ghép đôi lại."
        case .readinessCheckFailed(let reason):
            return "Kiểm tra kết nối thất bại: \(reason)"
        case .pairingPortNotFound:
            return "Không tìm thấy cổng ghép nối qua Bonjour. Hãy ghép đôi lại rồi thử lại."
        case .noRealUDIDAvailable:
            return "Không lấy được UDID thật."
        }
    }
}
