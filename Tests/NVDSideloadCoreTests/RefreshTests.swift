import XCTest
@testable import NVDSideloadCore

/// Test M5 — Gia hạn tay + Intent "Gia hạn ngay".
/// CHƯA CHẠY ĐƯỢC trên VM Linux (không có Swift) — chạy bằng `swift test` trên Mac.
/// Intent App (AppIntents) không test được trên Linux — kiểm tra tĩnh bằng
/// verify-skeleton.py (continuation luôn resume, do/catch foreground, tên "Gia hạn ngay").
final class RefreshTests: XCTestCase {
    private let selfBundleID = "com.NVD.sideload"
    private let account = NVDAppleAccount(
        name: "Mít Dũng", email: "test1@example.com",
        teamID: "ABCDE12345", isFreeAccount: true)
    private let cert = NVDCertificateInfo(
        name: "NVD Sideload - iPhone 15 Pro", serialNumber: "57F0",
        expirationDate: Date().addingTimeInterval(365 * 86400),
        hasPrivateKeyOnDevice: true)
    private let udid = "12345678-1234567890ABCDEF"

    private func makeApp(_ bundleID: String, name: String) -> NVDInstalledApp {
        NVDInstalledApp(
            name: name, bundleIdentifier: bundleID, version: "1.0",
            expirationDate: Date().addingTimeInterval(7 * 86400),
            signingAccountID: account.id)
    }

    // MARK: - Fake

    final class FakeRefreshGateway: NVDRefreshGateway {
        var order: [String] = []
        var failBundleIDs: Set<String> = []
        var newExpiration = Date().addingTimeInterval(7 * 86400)

        func refreshApp(
            _ app: NVDInstalledApp,
            certificate: NVDCertificateInfo,
            account: NVDAppleAccount,
            teamID: String,
            udid: String,
            signedIPAURL: URL
        ) async throws -> Date {
            order.append(app.bundleIdentifier)
            if failBundleIDs.contains(app.bundleIdentifier) {
                throw NVDRefreshError.refreshFailed(
                    bundleIdentifier: app.bundleIdentifier, message: "ký lại lỗi")
            }
            return newExpiration
        }
    }

    final class FakeNotifier: NVDRefreshNotifier {
        var scheduled: [(title: String, body: String)] = []

        func scheduleCompletionNotification(title: String, body: String) {
            scheduled.append((title, body))
        }
    }

    private func makeUseCase(
        vpnSequence: [NVDVPNReadiness] = [.connected(peerIP: "10.7.0.1")],
        udidError: NVDUDIDError? = nil,
        gateway: FakeRefreshGateway? = nil,
        notifier: FakeNotifier? = nil,
        networkPath: NVDNetworkPath = .wifi,
        documentsDirectory: URL? = nil,
        log: NVDDiagnosticsLog = NVDDiagnosticsLog()
    ) -> (NVDRefreshUseCase, FakeNotifier, FakeVPNProbe) {
        let probe = FakeVPNProbe(sequence: vpnSequence)
        let useCase = NVDRefreshUseCase(
            vpnReadiness: { await probe.check() },
            udidProvider: {
                if let udidError { throw udidError }
                return self.udid
            },
            refreshGateway: gateway,
            networkPath: { networkPath },
            sleep: { _ in },
            notifier: notifier,
            documentsDirectory: documentsDirectory,
            log: log)
        return (useCase, notifier ?? FakeNotifier(), probe)
    }

    /// Probe VPN giả — trả theo danh sách cho sẵn, đếm số lần probe.
    final class FakeVPNProbe {
        private let sequence: [NVDVPNReadiness]
        var probeCount = 0

        init(sequence: [NVDVPNReadiness]) { self.sequence = sequence }

        func check() async -> NVDVPNReadiness {
            probeCount += 1
            let index = min(probeCount - 1, sequence.count - 1)
            return sequence[index]
        }
    }

    /// Thư mục Documents giả có sẵn IPA đã ký cho các bundle cho trước.
    private func documentsWithSignedIPA(for bundleIDs: [String]) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NVDRefreshTest-\(UUID().uuidString)")
        for bundleID in bundleIDs {
            let appDir = dir.appendingPathComponent("Apps").appendingPathComponent(bundleID)
            try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
            try? Data("fake-ipa".utf8).write(to: appDir.appendingPathComponent("Refreshed.ipa"))
        }
        return dir
    }

    // MARK: - Tuần tự 1 nhóm, NVD cuối cùng, giữ NVD trong danh sách

    func testRefreshAllSequentialNVDLast() async {
        let gateway = FakeRefreshGateway()
        let docs = documentsWithSignedIPA(for: [selfBundleID, "com.test.brush"])
        let (useCase, _, _) = makeUseCase(
            gateway: gateway, documentsDirectory: docs)
        let apps = [makeApp(selfBundleID, name: "NVD Sideload"),
                    makeApp("com.test.brush", name: "Brush Jjaemu")]
        let report = await useCase.refreshAll(
            apps: apps, account: account, certificate: cert, teamID: account.teamID)

        XCTAssertNil(report.fatalError)
        XCTAssertEqual(report.refreshed.count, 2)
        // NVD đứng đầu danh sách đầu vào nhưng phải gia hạn CUỐI CÙNG.
        XCTAssertEqual(gateway.order, ["com.test.brush", selfBundleID])
        XCTAssertTrue(report.selfRefreshed)
    }

    func testNVDIncludedInRefreshList() async {
        let gateway = FakeRefreshGateway()
        let notifier = FakeNotifier()
        let docs = documentsWithSignedIPA(for: [selfBundleID])
        let (useCase, _, _) = makeUseCase(
            gateway: gateway, notifier: notifier, documentsDirectory: docs)
        let report = await useCase.refreshAll(
            apps: [makeApp(selfBundleID, name: "NVD Sideload")],
            account: account, certificate: cert, teamID: account.teamID)

        XCTAssertTrue(report.selfRefreshed)
        XCTAssertEqual(report.refreshed.count, 1)
        // Thông báo hoàn tất được lên lịch ngay khi bắt đầu cài lại chính mình.
        XCTAssertFalse(notifier.scheduled.isEmpty)
    }

    // MARK: - VPN: chờ tối đa 5 giây, fail nhanh noVPN

    func testNoVPNFailsFastWithoutCallingUDID() async {
        var udidCalled = false
        let probe = FakeVPNProbe(sequence: [.disconnected])
        let useCase = NVDRefreshUseCase(
            vpnReadiness: { await probe.check() },
            udidProvider: {
                udidCalled = true
                return self.udid
            },
            refreshGateway: FakeRefreshGateway(),
            sleep: { _ in },
            log: NVDDiagnosticsLog())
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: account, certificate: cert, teamID: account.teamID)

        XCTAssertEqual(report.fatalError, .noVPN)
        XCTAssertTrue(report.refreshed.isEmpty)
        XCTAssertFalse(udidCalled, "Không có VPN thì không được chạm tới UDID")
        // Tối đa 10 lần probe (5 giây / 0,5 giây) + 1 lần đầu = 11 lần.
        XCTAssertLessThanOrEqual(probe.probeCount, 11)
    }

    func testVPNConnectsOnThirdProbeThenRefreshProceeds() async {
        let gateway = FakeRefreshGateway()
        let docs = documentsWithSignedIPA(for: ["com.test.brush"])
        let (useCase, _, probe) = makeUseCase(
            vpnSequence: [.disconnected, .disconnected, .connected(peerIP: "10.7.0.1")],
            gateway: gateway, documentsDirectory: docs)
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: account, certificate: cert, teamID: account.teamID)

        XCTAssertNil(report.fatalError)
        XCTAssertEqual(report.refreshed.count, 1)
        XCTAssertEqual(probe.probeCount, 3)
    }

    // MARK: - Lỗi UDID không dịch thành lỗi VPN

    func testUDIDErrorIsNotVPNError() async {
        let (useCase, _, _) = makeUseCase(
            udidError: .lockdownFailed(code: -1, message: "không có giá trị UniqueDeviceID"),
            gateway: FakeRefreshGateway())
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: account, certificate: cert, teamID: account.teamID)

        XCTAssertEqual(report.fatalError, .noUDID(.lockdownFailed(code: -1, message: "không có giá trị UniqueDeviceID")))
        XCTAssertNotEqual(report.fatalError, .noVPN)
    }

    // MARK: - App lỗi không dừng cả nhóm

    func testPerAppFailureDoesNotStopOthers() async {
        let gateway = FakeRefreshGateway()
        gateway.failBundleIDs = ["com.test.brush"]
        let docs = documentsWithSignedIPA(for: ["com.test.brush", "com.test.other"])
        let (useCase, _, _) = makeUseCase(gateway: gateway, documentsDirectory: docs)
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush"),
                   makeApp("com.test.other", name: "Other")],
            account: account, certificate: cert, teamID: account.teamID)

        XCTAssertNil(report.fatalError)
        XCTAssertEqual(report.refreshed.count, 1)
        XCTAssertEqual(report.failed.count, 1)
        XCTAssertEqual(report.failed.first?.bundleIdentifier, "com.test.brush")
        XCTAssertEqual(gateway.order.count, 2, "App lỗi không được dừng cả nhóm")
    }

    func testMissingSignedIPAReportsDistinctError() async {
        let gateway = FakeRefreshGateway()
        let docs = documentsWithSignedIPA(for: ["com.test.other"])
        let (useCase, _, _) = makeUseCase(gateway: gateway, documentsDirectory: docs)
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: account, certificate: cert, teamID: account.teamID)

        XCTAssertNil(report.fatalError)
        XCTAssertEqual(report.failed.first?.error,
                       .missingSignedIPA(bundleIdentifier: "com.test.brush"))
        XCTAssertTrue(gateway.order.isEmpty, "Không có IPA thì không gọi gateway")
    }

    // MARK: - Thiếu tài khoản / chứng chỉ / gateway

    func testNoAccountReportsDistinctError() async {
        let (useCase, _, _) = makeUseCase(gateway: FakeRefreshGateway())
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: nil, certificate: cert, teamID: account.teamID)
        XCTAssertEqual(report.fatalError, .noAccount)
    }

    func testNoCertificateReportsDistinctError() async {
        let (useCase, _, _) = makeUseCase(gateway: FakeRefreshGateway())
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: account, certificate: nil, teamID: account.teamID)
        XCTAssertEqual(report.fatalError, .noCertificate)
    }

    func testNoGatewayReportsRefreshNotLinked() async {
        let docs = documentsWithSignedIPA(for: ["com.test.brush"])
        let (useCase, _, _) = makeUseCase(documentsDirectory: docs)
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: account, certificate: cert, teamID: account.teamID)
        XCTAssertEqual(report.failed.first?.error, .refreshNotLinked)
    }

    // MARK: - Dialog kết quả + 4G

    func testSummaryDialogCountsRefreshedAndFailed() async {
        let gateway = FakeRefreshGateway()
        gateway.failBundleIDs = ["com.test.brush"]
        let docs = documentsWithSignedIPA(for: ["com.test.brush", "com.test.other"])
        let (useCase, _, _) = makeUseCase(gateway: gateway, documentsDirectory: docs)
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush"),
                   makeApp("com.test.other", name: "Other")],
            account: account, certificate: cert, teamID: account.teamID)
        XCTAssertTrue(report.summaryDialog.contains("1/2"))
        XCTAssertTrue(report.summaryDialog.contains("com.test.brush"))
    }

    func testCellularFallbackIsLogged() async {
        let gateway = FakeRefreshGateway()
        let docs = documentsWithSignedIPA(for: ["com.test.brush"])
        let log = NVDDiagnosticsLog()
        let (useCase, _, _) = makeUseCase(
            gateway: gateway, networkPath: .cellular,
            documentsDirectory: docs, log: log)
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: account, certificate: cert, teamID: account.teamID)
        XCTAssertNil(report.fatalError)
        XCTAssertTrue(log.entries(for: .refresh).contains {
            $0.message.contains("4G")
        }, "Wi-Fi tắt thì gia hạn qua 4G và phải ghi log")
    }

    func testNoVPNFatalDialogMentionsVPN() async {
        let (useCase, _, _) = makeUseCase(
            vpnSequence: [.disconnected], gateway: FakeRefreshGateway())
        let report = await useCase.refreshAll(
            apps: [makeApp("com.test.brush", name: "Brush")],
            account: account, certificate: cert, teamID: account.teamID)
        XCTAssertTrue(report.summaryDialog.contains("LocalDevVPN"))
    }
}
