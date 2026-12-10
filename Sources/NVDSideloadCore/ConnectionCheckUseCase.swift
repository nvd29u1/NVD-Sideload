import Foundation

/// Kết quả "Kiểm tra kết nối" — UDID và VPN báo cáo ĐỘC LẬP, không gộp.
/// Lỗi UDID KHÔNG BAO GIỜ dịch thành lỗi VPN (sửa tận gốc lỗi build 10:
/// "Gia hạn tất cả" báo lỗi VPN trong khi gốc là lỗi UDID).
public struct NVDConnectionCheckResult: Equatable {
    /// UDID thật khi lấy được, nil khi chưa lấy được.
    public let udid: String?
    /// Nguồn UDID (MobileGestalt / tệp Lockdown / tunnel), nil khi chưa lấy được.
    public let udidSource: NVDDeviceService.UDIDSource?
    /// Lỗi UDID phân biệt từng điểm gãy (a)–(e), nil khi lấy được UDID.
    public let udidError: NVDUDIDError?
    /// Địa chỉ loopback hiển thị — chỉ 10.7.*, mặc định 10.7.0.1.
    public let loopbackAddress: String
    /// Trạng thái VPN — chỉ trả về trạng thái VPN, không dính lỗi UDID.
    public let vpn: NVDVPNReadiness

    public var hasRealUDID: Bool { udid != nil }
}

/// UseCase "Kiểm tra kết nối" (M2): chạy DeviceService.fetchUDID() + probe VPN.
/// Probe VPN được inject để test chứng minh: kiểm tra VPN không gọi fetchUDID.
public final class NVDConnectionCheckUseCase {
    private let deviceService: NVDDeviceService
    private let vpnProbe: (String) async -> NVDVPNReadiness
    private let log: NVDDiagnosticsLog

    public init(
        deviceService: NVDDeviceService,
        vpnProbe: @escaping (String) async -> NVDVPNReadiness = { peer in
            await NVDVPNProbe.check(peerIP: peer)
        },
        log: NVDDiagnosticsLog = .shared
    ) {
        self.deviceService = deviceService
        self.vpnProbe = vpnProbe
        self.log = log
    }

    public func run() async -> NVDConnectionCheckResult {
        // Chạy cả hai, độc lập — bên nào lỗi cũng không chặn bên kia.
        let vpn = await vpnProbe(NVDVPN.defaultLoopbackPeer)
        let loopback = NVDVPN.displayLoopbackAddress(
            for: vpn.isConnected ? NVDVPN.defaultLoopbackPeer : nil)

        var udid: String?
        var source: NVDDeviceService.UDIDSource?
        var udidError: NVDUDIDError?
        do {
            let result = try await deviceService.fetchUDID()
            udid = result.udid
            source = result.source
        } catch let error as NVDUDIDError {
            udidError = error
            log.log(.tunnel, "Kiểm tra kết nối: chưa lấy được UDID thật — \(error.userMessage)")
        } catch {
            udidError = .noRealUDIDAvailable
            log.log(.tunnel, "Kiểm tra kết nối: lỗi UDID không rõ: \(error)")
        }

        return NVDConnectionCheckResult(
            udid: udid, udidSource: source, udidError: udidError,
            loopbackAddress: loopback, vpn: vpn)
    }
}
