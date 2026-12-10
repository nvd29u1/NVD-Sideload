import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// TCP probe tới peer utun — CHỈ kiểm tra VPN, KHÔNG chạm tới đường lấy UDID.
/// (M0 chỉ có enum NVDVPNReadiness + helper hiển thị loopback; probe thêm ở M2.)
/// Trả .connected(peerIP:) khi TCP nối được tới peer trong timeout,
/// .disconnected khi nối thất bại. Lỗi probe không bao giờ dịch thành lỗi UDID
/// và ngược lại — hai đường kiểm tra độc lập (sửa tận gốc lỗi build 10).
public enum NVDVPNProbe {
    /// Probe mặc định: peer utun 10.7.0.1, cổng RP 49152, timeout 3 giây.
    /// Nối TCP tới peer là đủ chứng minh đường tunnel còn sống; cổng dùng
    /// NVDVPN.remotePairingPort (49152, cổng RP — KHÔNG phải cổng RSD hardcode).
    public static func check(
        peerIP: String = NVDVPN.defaultLoopbackPeer,
        port: UInt16 = NVDVPN.remotePairingPort,
        timeout: TimeInterval = 3
    ) async -> NVDVPNReadiness {
        let reachable = await withTaskGroup(of: Bool.self) { group in
            group.addTask { tcpConnect(host: peerIP, port: port, timeout: timeout) }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(timeout, 0.1) * 1_000_000_000))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        return reachable ? .connected(peerIP: peerIP) : .disconnected
    }

    /// TCP connect chặn (socket BSD) — chạy trên cả Darwin và Linux.
    /// Lưu ý: Task bị hủy khi hết timeout thì thread connect vẫn chờ tới
    /// SO_SNDTIMEO rồi tự thoát; không giữ tài nguyên lâu.
    private static func tcpConnect(host: String, port: UInt16, timeout: TimeInterval) -> Bool {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let res else { return false }
        defer { freeaddrinfo(res) }
        let fd = socket(res.pointee.ai_family, res.pointee.ai_socktype, res.pointee.ai_protocol)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let result = connect(fd, res.pointee.ai_addr, res.pointee.ai_addrlen)
        return result == 0
    }
}
