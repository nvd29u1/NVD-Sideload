import XCTest
@testable import NVDSideloadCore

/// Test M4 — Ký + cài IPA.
/// CHƯA CHẠY ĐƯỢC trên VM Linux (không có Swift) — chạy bằng `swift test` trên Mac.
final class SigningTests: XCTestCase {
    private let account = NVDAppleAccount(
        name: "Kỹ thuật SCN", email: "test1@example.com",
        teamID: "ABCDE12345", isFreeAccount: true)
    private let cert = NVDCertificateInfo(
        name: "NVD Sideload - iPhone 15 Pro", serialNumber: "1111",
        expirationDate: Date().addingTimeInterval(365 * 86400),
        hasPrivateKeyOnDevice: true)
    private let ipaURL = URL(fileURLWithPath: "/tmp/TestApp.ipa")
    private let signedURL = URL(fileURLWithPath: "/tmp/TestApp-signed.ipa")
    private let udid = "12345678-1234567890ABCDEF"

    // MARK: - Fake

    final class FakeSigningService: NVDSigningService {
        var info = NVDIPAInfo(name: "Test App", bundleIdentifier: "com.test.app",
                              version: "1.0", buildVersion: "1")
        var readError: NVDSigningError?
        var signError: NVDSigningError?
        var signedURL: URL
        var signCallCount = 0

        init(signedURL: URL) { self.signedURL = signedURL }

        func readIPAInfo(at ipaURL: URL) throws -> NVDIPAInfo {
            if let readError { throw readError }
            return info
        }

        func signIPA(at ipaURL: URL, certificate: NVDCertificateInfo,
                     account: NVDAppleAccount, teamID: String,
                     udid: String) async throws -> URL {
            signCallCount += 1
            if let signError { throw signError }
            return signedURL
        }
    }

    final class FakeInstallGateway: NVDInstallGateway {
        var installError: Error?
        var isInstalled = true
        var installCallCount = 0
        var installedBundleIDs: [String] = []

        func installSignedIPA(at signedIPAURL: URL, bundleIdentifier: String) async throws {
            installCallCount += 1
            installedBundleIDs.append(bundleIdentifier)
            if let installError { throw installError }
        }

        func isAppInstalled(bundleIdentifier: String) async throws -> Bool {
            isInstalled
        }
    }

    private func makeUseCase(
        signing: FakeSigningService? = nil,
        gateway: FakeInstallGateway? = nil,
        networkPath: NVDNetworkPath = .wifi,
        remainingAppIDs: Int = 5,
        knownBundles: Set<String> = [],
        log: NVDDiagnosticsLog = NVDDiagnosticsLog()
    ) -> NVDInstallUseCase {
        NVDInstallUseCase(
            signing: signing, installGateway: gateway,
            networkPath: { networkPath },
            remainingAppIDs: { remainingAppIDs },
            knownBundleIdentifiers: { knownBundles },
            log: log)
    }

    // MARK: - Ký

    func testSignWithoutCertificateReportsNoCertificate() async {
        let signing = FakeSigningService(signedURL: signedURL)
        let gateway = FakeInstallGateway()
        let useCase = makeUseCase(signing: signing, gateway: gateway)
        do {
            _ = try await useCase.signAndInstall(
                ipaURL: ipaURL, certificate: nil, account: account,
                teamID: account.teamID, udid: udid)
            XCTFail("Ký thiếu cert phải throw .noCertificate")
        } catch let error as NVDInstallError {
            XCTAssertEqual(error, .signing(.noCertificate))
        }
        XCTAssertEqual(signing.signCallCount, 0, "Thiếu cert thì chưa gọi ký")
        XCTAssertEqual(gateway.installCallCount, 0)
    }

    func testAppIDsExhaustedReportsCorrectError() async {
        let signing = FakeSigningService(signedURL: signedURL)
        let gateway = FakeInstallGateway()
        let useCase = makeUseCase(signing: signing, gateway: gateway, remainingAppIDs: 0)
        do {
            _ = try await useCase.signAndInstall(
                ipaURL: ipaURL, certificate: cert, account: account,
                teamID: account.teamID, udid: udid)
            XCTFail("Hết App ID phải throw .appIDsExhausted")
        } catch let error as NVDInstallError {
            XCTAssertEqual(error, .signing(.appIDsExhausted(remaining: 0)))
        }
        XCTAssertEqual(signing.signCallCount, 0, "Hết App ID thì chưa gọi ký")
    }

    func testKnownBundleDoesNotConsumeAppID() async throws {
        let signing = FakeSigningService(signedURL: signedURL)
        let gateway = FakeInstallGateway()
        let useCase = makeUseCase(signing: signing, gateway: gateway,
                                  remainingAppIDs: 0, knownBundles: ["com.test.app"])
        let app = try await useCase.signAndInstall(
            ipaURL: ipaURL, certificate: cert, account: account,
            teamID: account.teamID, udid: udid)
        XCTAssertEqual(app.bundleIdentifier, "com.test.app")
        XCTAssertEqual(signing.signCallCount, 1)
    }

    func testRemainingAppIDsAfterInstall() {
        let useCase = makeUseCase(remainingAppIDs: 5)
        XCTAssertEqual(
            useCase.remainingAppIDsAfterInstall(current: 5, bundleIdentifier: "com.moi.app"), 4)
        let known = makeUseCase(remainingAppIDs: 5, knownBundles: ["com.test.app"])
        XCTAssertEqual(
            known.remainingAppIDsAfterInstall(current: 5, bundleIdentifier: "com.test.app"), 5)
    }

    func testIPAInfoParsing() throws {
        let plist: [String: Any] = [
            "CFBundleDisplayName": "Test App",
            "CFBundleIdentifier": "com.test.app",
            "CFBundleShortVersionString": "1.2",
            "CFBundleVersion": "3",
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0)
        let info = try NVDIPAInfo.parseInfoPlist(data)
        XCTAssertEqual(info.name, "Test App")
        XCTAssertEqual(info.bundleIdentifier, "com.test.app")
        XCTAssertEqual(info.version, "1.2")
        XCTAssertEqual(info.buildVersion, "3")
    }

    func testIPAInfoParsingMissingBundleIDThrowsInvalidIPA() {
        let plist: [String: Any] = ["CFBundleShortVersionString": "1.0"]
        let data = try! PropertyListSerialization.data(
            fromPropertyList: plist, format: .xml, options: 0)
        XCTAssertThrowsError(try NVDIPAInfo.parseInfoPlist(data)) { error in
            guard let signingError = error as? NVDSigningError else {
                return XCTFail("Phải là NVDSigningError")
            }
            if case .invalidIPA = signingError { } else {
                XCTFail("Phải là .invalidIPA, nhận \(signingError)")
            }
        }
    }

    // MARK: - Cài qua tunnel mock

    func testInstallViaTunnelMockReportsStepsInOrder() async throws {
        let signing = FakeSigningService(signedURL: signedURL)
        let gateway = FakeInstallGateway()
        let useCase = makeUseCase(signing: signing, gateway: gateway)
        var steps: [NVDInstallUseCase.Step] = []
        let app = try await useCase.signAndInstall(
            ipaURL: ipaURL, certificate: cert, account: account,
            teamID: account.teamID, udid: udid,
            onStep: { step, _ in steps.append(step) })
        XCTAssertEqual(steps, [.readingIPA, .signing, .installing, .verifying, .done])
        XCTAssertEqual(gateway.installCallCount, 1)
        XCTAssertEqual(gateway.installedBundleIDs, ["com.test.app"])
        XCTAssertEqual(app.name, "Test App")
        XCTAssertEqual(app.signingAccountID, account.id)
        // Tài khoản miễn phí: hạn 7 ngày.
        XCTAssertNotNil(app.expirationDate)
        let days = app.expirationDate!.timeIntervalSinceNow / 86400
        XCTAssertTrue(days > 6 && days <= 7, "Hạn phải ~7 ngày, nhận \(days)")
    }

    func testInstallFailureIsDistinctError() async {
        let signing = FakeSigningService(signedURL: signedURL)
        let gateway = FakeInstallGateway()
        gateway.installError = NSError(domain: "tunnel", code: -1,
                                       userInfo: [NSLocalizedDescriptionKey: "tunnel đứt"])
        let useCase = makeUseCase(signing: signing, gateway: gateway)
        do {
            _ = try await useCase.signAndInstall(
                ipaURL: ipaURL, certificate: cert, account: account,
                teamID: account.teamID, udid: udid)
            XCTFail("Cài lỗi phải throw .installFailed")
        } catch let error as NVDInstallError {
            if case .installFailed = error { } else {
                XCTFail("Phải là .installFailed, nhận \(error)")
            }
        }
    }

    func testVerificationFailedWhenAppNotInstalled() async {
        let signing = FakeSigningService(signedURL: signedURL)
        let gateway = FakeInstallGateway()
        gateway.isInstalled = false
        let useCase = makeUseCase(signing: signing, gateway: gateway)
        do {
            _ = try await useCase.signAndInstall(
                ipaURL: ipaURL, certificate: cert, account: account,
                teamID: account.teamID, udid: udid)
            XCTFail("App không có trên máy sau khi cài phải throw .verificationFailed")
        } catch let error as NVDInstallError {
            XCTAssertEqual(error, .verificationFailed(bundleIdentifier: "com.test.app"))
        }
    }

    // MARK: - Wi-Fi / 4G fallback

    func testWiFiFirstCellularFallbackLog() async throws {
        let wifiLog = NVDDiagnosticsLog()
        let wifiUseCase = makeUseCase(
            signing: FakeSigningService(signedURL: signedURL),
            gateway: FakeInstallGateway(), networkPath: .wifi, log: wifiLog)
        _ = try await wifiUseCase.signAndInstall(
            ipaURL: ipaURL, certificate: cert, account: account,
            teamID: account.teamID, udid: udid)
        XCTAssertTrue(wifiLog.entries().contains {
            $0.category == .tunnel && $0.message.contains("Wi-Fi")
        })

        let cellularLog = NVDDiagnosticsLog()
        let cellularUseCase = makeUseCase(
            signing: FakeSigningService(signedURL: signedURL),
            gateway: FakeInstallGateway(), networkPath: .cellular, log: cellularLog)
        _ = try await cellularUseCase.signAndInstall(
            ipaURL: ipaURL, certificate: cert, account: account,
            teamID: account.teamID, udid: udid)
        XCTAssertTrue(cellularLog.entries().contains {
            $0.category == .tunnel && $0.message.contains("4G")
        })
    }

    func testNoInstallGatewayReportsDistinctError() async {
        let signing = FakeSigningService(signedURL: signedURL)
        let useCase = makeUseCase(signing: signing, gateway: nil)
        do {
            _ = try await useCase.signAndInstall(
                ipaURL: ipaURL, certificate: cert, account: account,
                teamID: account.teamID, udid: udid)
            XCTFail("Không có gateway cài phải throw .noInstallGateway")
        } catch let error as NVDInstallError {
            XCTAssertEqual(error, .noInstallGateway)
        }
    }
}
