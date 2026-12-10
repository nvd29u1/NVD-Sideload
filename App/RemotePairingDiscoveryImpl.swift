import Foundation

/// Khám phá cổng RP/RSD qua Bonjour `_remotepairing._tcp.` (plan §4.1).
/// Không tìm được service trong timeout thì trả nil — DeviceService báo
/// .pairingPortNotFound, KHÔNG thử mò cổng. Cổng RP mặc định đã biết là 49152
/// nhưng code không dùng nó làm fallback: chỉ dùng cổng Bonjour tìm được.
final class NVDNetServiceRemotePairingDiscovery: NSObject, NVDRemotePairingDiscovery,
                                                  NetServiceBrowserDelegate, NetServiceDelegate {
    private var browser: NetServiceBrowser?
    private var resolvingService: NetService?
    private var continuation: CheckedContinuation<UInt16?, Never>?
    private var finished = false

    func discoverRemotePairingPort(timeout: TimeInterval) async -> UInt16? {
        await withCheckedContinuation { (continuation: CheckedContinuation<UInt16?, Never>) in
            self.continuation = continuation
            self.finished = false
            let browser = NetServiceBrowser()
            browser.delegate = self
            self.browser = browser
            browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
            // Hết timeout mà chưa thấy service thì trả nil (không mò cổng).
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(timeout, 0.1) * 1_000_000_000))
                self.finish(with: nil)
            }
        }
    }

    private func finish(with port: UInt16?) {
        guard !finished else { return }
        finished = true
        browser?.stop()
        browser = nil
        resolvingService?.stop()
        resolvingService = nil
        continuation?.resume(returning: port)
        continuation = nil
    }

    // MARK: NetServiceBrowserDelegate

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService,
                           moreComing: Bool) {
        // Thấy service đầu tiên thì resolve lấy port, không chờ thêm.
        guard resolvingService == nil else { return }
        resolvingService = service
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        NVDDiagnosticsLog.shared.log(.tunnel,
            "Bonjour _remotepairing._tcp. tìm kiếm thất bại: \(errorDict)")
        finish(with: nil)
    }

    // MARK: NetServiceDelegate

    func netServiceDidResolveAddress(_ sender: NetService) {
        finish(with: UInt16(sender.port))
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        NVDDiagnosticsLog.shared.log(.tunnel,
            "Bonjour resolve _remotepairing._tcp. thất bại: \(errorDict)")
        finish(with: nil)
    }
}
