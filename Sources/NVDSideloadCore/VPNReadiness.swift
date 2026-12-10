import Foundation

/// Trạng thái VPN — TÁCH KHỎI fetch UDID (sửa tận gốc lỗi build 10:
/// kiểm tra sẵn sàng VPN gọi fetchUDID nên lỗi UDID bị dịch thành lỗi VPN).
/// VPN chỉ trả về trạng thái VPN; UDID lỗi thì trả lỗi UDID riêng.
public enum NVDVPNReadiness: Equatable {
    case connected(peerIP: String)
    case disconnected
    case unknown

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

public enum NVDVPN {
    /// Cổng RP mặc định của minimuxer (MinimuxerConstants.remotePairingPort).
    public static let remotePairingPort: UInt16 = 49152
    /// Peer utun mặc định khi không suy ra được peer nào khác.
    public static let defaultLoopbackPeer = "10.7.0.1"

    /// Chỉ nhận peer thuộc dải 10.7.* làm địa chỉ loopback hiển thị.
    /// IP LAN (192.168.x) KHÔNG bao giờ được hiện ở dòng loopback (lỗi build 9).
    public static func displayLoopbackAddress(for peerIP: String?) -> String {
        guard let peerIP, peerIP.hasPrefix("10.7.") else { return defaultLoopbackPeer }
        return peerIP
    }

    /// URL scheme bật/tắt LocalDevVPN ngoài (đường B đã kiểm chứng — không nhúng VPN thật
    /// vì tài khoản miễn phí không được cấp entitlement packet-tunnel, LocalDevVPN không license).
    public static func enableURL(scheme: String = "nvdsideload") -> URL? {
        URL(string: "localdevvpn://enable?scheme=\(scheme)")
    }

    public static func disableURL(scheme: String = "nvdsideload") -> URL? {
        URL(string: "localdevvpn://disable?scheme=\(scheme)")
    }
}
