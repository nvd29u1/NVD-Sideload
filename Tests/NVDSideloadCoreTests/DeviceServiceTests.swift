import XCTest
@testable import NVDSideloadCore

/// Test M2 — DeviceService + Pairing + Kiểm tra kết nối.
/// Mỗi điểm gãy (a)–(e) (§30) phải trả đúng error riêng; VPN readiness
/// không gọi fetchUDID; tệp Lockdown có UDID, tệp RP không có UDID.
/// CHƯA CHẠY ĐƯỢC trên VM Linux (không có Swift) — chạy bằng `swift test` trên Mac.
final class DeviceServiceTests: XCTestCase {
    private let realUDID = "12345678-1234567890ABCDEF"

    // MARK: - Fake

    final class FakeMinimuxerGateway: NVDMinimuxerGateway {
        var isInitialized = true
        var pairingFileURL: URL? = URL(fileURLWithPath: "/tmp/PairingFile_RemoteRP.plist")
        var deviceEndpointIP: String? = "10.7.0.1"
        var isReady = true
        var readinessFailureReason: String?

        var ensureError: NVDUDIDError?
        var createPairingError: NVDUDIDError?
        var lockdownConnectError: NVDUDIDError?
        var lockdownGetValueError: NVDUDIDError?
        var lockdownValue: String? = "12345678-1234567890ABCDEF"
        var reloadError: Error?

        var ensureCallCount = 0
        var createPairingCallCount = 0
        var createPairingPort: UInt16?
        var reloadCallCount = 0
        var reloadURL: URL?

        func ensureRPConnection() throws {
            ensureCallCount += 1
            if let ensureError { throw ensureError }
        }

        func createRPPairing(endpointIP: String, remotePairingPort: UInt16) throws {
            createPairingCallCount += 1
            createPairingPort = remotePairingPort
            if let createPairingError { throw createPairingError }
        }

        func lockdownConnectRSD() throws {
            if let lockdownConnectError { throw lockdownConnectError }
        }

        func lockdownGetValue(key: String) throws -> String? {
            if let lockdownGetValueError { throw lockdownGetValueError }
            return lockdownValue
        }

        func reloadPairingFile(from url: URL) throws {
            reloadCallCount += 1
            reloadURL = url
            if let reloadError { throw reloadError }
        }
    }

    final class FakeRemotePairingDiscovery: NVDRemotePairingDiscovery {
        var port: UInt16? = 49152
        var callCount = 0

        func discoverRemotePairingPort(timeout: TimeInterval) async -> UInt16? {
            callCount += 1
            return port
        }
    }

    final class FakeSelfPairingSession: NVDSelfPairingSession {
        var resultData: Data?
        var error: NVDPairingError?
        var started = false
        var startTimeout: TimeInterval?
        var codeReported: String?
        var shouldBlock = false
        private var continuation: CheckedContinuation<Void, Never>?

        func start(timeout: TimeInterval, onCode: @escaping (String) -> Void) async throws -> Data {
            startTimeout = timeout
            started = true
            onCode("123456")
            codeReported = "123456"
            if shouldBlock {
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    continuation = c
                }
            }
            if let error { throw error }
            return resultData ?? Data()
        }

        func finishBlocking() {
            continuation?.resume()
            continuation = nil
        }

        func cancel() {}
    }

    // MARK: - Fixture

    /// Lỗi stub có mô tả ổn định để kiểm tra reason của NVDPairingError.
    private struct StubError: Error, CustomStringConvertible {
        let description: String
    }

    private func makeTempStore() throws -> (NVDPairingFileStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NVDDeviceServiceTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (NVDPairingFileStore(documentsDirectory: dir), dir)
    }

    private func lockdownPlistData(udid: String = "12345678-1234567890ABCDEF") throws -> Data {
        let dict: [String: Any] = ["UDID": udid, "EscrowBag": Data([1, 2, 3])]
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    private func rpPlistData() throws -> Data {
        let dict: [String: Any] = ["identifier": "11111111-2222-3333-4444-555555555555",
                                   "private_key": Data([1]), "public_key": Data([2])]
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
    }

    private func makeService(gateway: NVDMinimuxerGateway?,
                             store: NVDPairingFileStore,
                             discovery: NVDRemotePairingDiscovery? = nil) -> NVDDeviceService {
        NVDDeviceService(gateway: gateway, pairingFiles: store,
                         discovery: discovery ?? FakeRemotePairingDiscovery())
    }

    private func assertThrowsUDIDError(
        _ expected: NVDUDIDError,
        _ body: () async throws -> NVDDeviceService.UDIDResult,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await body()
            XCTFail("phải throw \(expected)", file: file, line: line)
        } catch let error as NVDUDIDError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("sai loại lỗi: \(error)", file: file, line: line)
        }
    }

    // MARK: - UDID: tệp Lockdown là đường chính, tệp RP không có UDID

    func testFetchUDIDFromLockdownFile() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try lockdownPlistData().write(to: store.lockdownFileURL)
        let gateway = FakeMinimuxerGateway()
        let service = makeService(gateway: gateway, store: store)
        let result = try await service.fetchUDID()
        XCTAssertEqual(result.udid, realUDID)
        XCTAssertEqual(result.source, .pairingFile)
        XCTAssertEqual(gateway.ensureCallCount, 0, "đã có UDID từ tệp thì không chạm tunnel")
    }

    func testRPFileHasNoUDIDFallsThroughToTunnel() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try rpPlistData().write(to: store.remotePairingFileURL)
        let gateway = FakeMinimuxerGateway()
        let service = makeService(gateway: gateway, store: store)
        let result = try await service.fetchUDID()
        XCTAssertEqual(result.udid, realUDID)
        XCTAssertEqual(result.source, .tunnel)
        XCTAssertEqual(gateway.ensureCallCount, 1)
    }

    func testUDIDFormat25Chars() {
        XCTAssertEqual(realUDID.count, 25, "định dạng 8-16 phải đúng 25 ký tự")
        XCTAssertTrue(NVDUDID.isRealUDID(realUDID))
        XCTAssertFalse(NVDUDID.isRealUDID("11111111-2222-3333-4444-555555555555"))
    }

    // MARK: - 5 điểm gãy (a)–(e) + cổng Bonjour

    func testGatewayNilIsPointA() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        await assertThrowsUDIDError(.gatewayNotInitialized) {
            try await self.makeService(gateway: nil, store: store).fetchUDID()
        }
    }

    func testPairingFileNilIsPointA() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        gateway.pairingFileURL = nil
        await assertThrowsUDIDError(.gatewayNotInitialized) {
            try await self.makeService(gateway: gateway, store: store).fetchUDID()
        }
    }

    func testEndpointNilIsPointB() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        gateway.deviceEndpointIP = nil
        await assertThrowsUDIDError(.endpointUnavailable) {
            try await self.makeService(gateway: gateway, store: store).fetchUDID()
        }
    }

    func testPairingFailedIsPointC() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        gateway.createPairingError = .pairingFailed(code: 42)
        await assertThrowsUDIDError(.pairingFailed(code: 42)) {
            try await self.makeService(gateway: gateway, store: store).fetchUDID()
        }
    }

    func testLockdownFailedIsPointD() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        gateway.lockdownConnectError = .lockdownFailed(code: 7, message: "từ chối")
        await assertThrowsUDIDError(.lockdownFailed(code: 7, message: "từ chối")) {
            try await self.makeService(gateway: gateway, store: store).fetchUDID()
        }
    }

    func testLockdownNoValueIsPointD() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        gateway.lockdownValue = nil
        await assertThrowsUDIDError(
            .lockdownFailed(code: -1, message: "không có giá trị UniqueDeviceID")) {
            try await self.makeService(gateway: gateway, store: store).fetchUDID()
        }
    }

    func testReadinessFailedIsPointE() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        gateway.isReady = false
        gateway.readinessFailureReason = "tunnel chưa mở"
        await assertThrowsUDIDError(.readinessCheckFailed(reason: "tunnel chưa mở")) {
            try await self.makeService(gateway: gateway, store: store).fetchUDID()
        }
    }

    func testPairingPortNotFoundWhenBonjourFindsNothing() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let discovery = FakeRemotePairingDiscovery()
        discovery.port = nil
        await assertThrowsUDIDError(.pairingPortNotFound) {
            try await self.makeService(gateway: FakeMinimuxerGateway(), store: store,
                                       discovery: discovery).fetchUDID()
        }
    }

    func testDiscoveredPortPassedToTunnelNotHardcoded() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        let discovery = FakeRemotePairingDiscovery()
        discovery.port = 50000
        let service = makeService(gateway: gateway, store: store, discovery: discovery)
        let result = try await service.fetchUDID()
        XCTAssertEqual(result.source, .tunnel)
        XCTAssertEqual(gateway.createPairingPort, 50000,
                       "cổng phải lấy từ Bonjour, không hardcode")
    }

    func testDiscoveredDefaultRPPort49152() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        let discovery = FakeRemotePairingDiscovery()
        discovery.port = NVDVPN.remotePairingPort
        XCTAssertEqual(NVDVPN.remotePairingPort, 49152)
        let service = makeService(gateway: gateway, store: store, discovery: discovery)
        _ = try await service.fetchUDID()
        XCTAssertEqual(gateway.createPairingPort, 49152)
    }

    // MARK: - MobileGestalt

    func testMobileGestaltNilOnLinux() {
#if os(Linux)
        XCTAssertNil(NVDDeviceService.mobileGestaltUDID())
#endif
    }

    // MARK: - Kiểm tra kết nối: UDID và VPN độc lập

    func testConnectionCheckReportsUDIDErrorAndVPNSeparately() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gateway = FakeMinimuxerGateway()
        gateway.createPairingError = .pairingFailed(code: 42)
        let service = makeService(gateway: gateway, store: store)
        let useCase = NVDConnectionCheckUseCase(deviceService: service) { _ in
            .connected(peerIP: "10.7.0.1")
        }
        let result = await useCase.run()
        XCTAssertNil(result.udid, "lỗi UDID thì không có UDID thật")
        XCTAssertEqual(result.udidError, .pairingFailed(code: 42))
        XCTAssertEqual(result.vpn, .connected(peerIP: "10.7.0.1"),
                       "lỗi UDID không được dịch thành lỗi VPN")
        XCTAssertEqual(result.loopbackAddress, "10.7.0.1")
        XCTAssertEqual(gateway.ensureCallCount, 1,
                       "probe VPN không gọi fetchUDID — gateway chỉ được chạm 1 lần")
    }

    func testConnectionCheckHappyPath() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = makeService(gateway: FakeMinimuxerGateway(), store: store)
        let useCase = NVDConnectionCheckUseCase(deviceService: service) { _ in
            .connected(peerIP: "10.7.0.1")
        }
        let result = await useCase.run()
        XCTAssertTrue(result.hasRealUDID)
        XCTAssertEqual(result.udid, realUDID)
        XCTAssertEqual(result.udidSource, .tunnel)
        XCTAssertNil(result.udidError)
        XCTAssertEqual(result.loopbackAddress, "10.7.0.1")
    }

    // MARK: - Ghép đôi

    func testPairingTimeoutIs180() {
        XCTAssertEqual(NVDPairingUseCase.pairingTimeout, 180)
    }

    func testSelfPairingSavesFileAndReloadsGateway() async throws {
        let (store, dir) = try makeTempStore()
        defer {
            try? FileManager.default.removeItem(at: dir)
            NVDPairingState.markUnpaired()
        }
        let gateway = FakeMinimuxerGateway()
        let useCase = NVDPairingUseCase(store: store, gateway: gateway)
        let session = FakeSelfPairingSession()
        session.resultData = try rpPlistData()
        try await useCase.startSelfPairing(session: session) { _ in }
        XCTAssertEqual(session.startTimeout, 180)
        XCTAssertEqual(session.codeReported, "123456")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.remotePairingFileURL.path),
                      "phải lưu PairingFile_RemoteRP.plist vào Documents")
        XCTAssertEqual(gateway.reloadCallCount, 1, "phải nạp lại minimuxer sau khi pair xong")
        XCTAssertEqual(gateway.reloadURL, store.remotePairingFileURL)
        XCTAssertTrue(NVDPairingState.isPaired(store: store))
    }

    func testSelfPairingReloadFailureSurfacesError() async throws {
        let (store, dir) = try makeTempStore()
        defer {
            try? FileManager.default.removeItem(at: dir)
            NVDPairingState.markUnpaired()
        }
        let gateway = FakeMinimuxerGateway()
        gateway.reloadError = StubError(description: "nạp lại lỗi")
        let useCase = NVDPairingUseCase(store: store, gateway: gateway)
        let session = FakeSelfPairingSession()
        session.resultData = try rpPlistData()
        do {
            try await useCase.startSelfPairing(session: session) { _ in }
            XCTFail("lỗi nạp lại phải hiện cho người dùng, không log lặng")
        } catch let error as NVDPairingError {
            XCTAssertEqual(error, .reloadFailed(reason: "nạp lại lỗi"))
        }
    }

    func testSessionGuardRejectsSecondSession() async throws {
        let (store, dir) = try makeTempStore()
        defer {
            try? FileManager.default.removeItem(at: dir)
            NVDPairingState.markUnpaired()
        }
        let useCase = NVDPairingUseCase(store: store, gateway: nil)
        let session = FakeSelfPairingSession()
        session.shouldBlock = true
        session.resultData = try rpPlistData()
        let first = Task { try await useCase.startSelfPairing(session: session) { _ in } }
        var waited = 0
        while !session.started && waited < 200 {
            try await Task.sleep(nanoseconds: 10_000_000)
            waited += 1
        }
        XCTAssertTrue(session.started, "phiên đầu phải bắt đầu trước khi thử phiên hai")
        do {
            try await useCase.startSelfPairing(session: FakeSelfPairingSession()) { _ in }
            XCTFail("phiên thứ hai phải bị session guard từ chối")
        } catch let error as NVDPairingError {
            XCTAssertEqual(error, .sessionAlreadyActive)
        }
        session.finishBlocking()
        try await first.value
    }

    func testImportLockdownFile() async throws {
        let (store, dir) = try makeTempStore()
        defer {
            try? FileManager.default.removeItem(at: dir)
            NVDPairingState.markUnpaired()
        }
        let useCase = NVDPairingUseCase(store: store, gateway: nil)
        try useCase.importLockdownFile(data: try lockdownPlistData())
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.lockdownFileURL.path))
        XCTAssertEqual(store.savedLockdownUDID(), realUDID)
        XCTAssertTrue(NVDPairingState.isPaired(store: store))
    }

    func testImportRPFileIsRejected() async throws {
        let (store, dir) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let useCase = NVDPairingUseCase(store: store, gateway: nil)
        do {
            try useCase.importLockdownFile(data: try rpPlistData())
            XCTFail("tệp RP không có UDID phải bị từ chối")
        } catch let error as NVDPairingError {
            XCTAssertEqual(error, .invalidPairingFile)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.lockdownFileURL.path))
    }

    func testPairingStateRoundTrip() throws {
        let (store, dir) = try makeTempStore()
        defer {
            try? FileManager.default.removeItem(at: dir)
            NVDPairingState.markUnpaired()
        }
        NVDPairingState.markUnpaired()
        XCTAssertFalse(NVDPairingState.isPaired(store: store))
        NVDPairingState.markPaired()
        XCTAssertTrue(NVDPairingState.isPaired(store: store))
        NVDPairingState.markUnpaired()
        XCTAssertFalse(NVDPairingState.isPaired(store: store))
    }
}
