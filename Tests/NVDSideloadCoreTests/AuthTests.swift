import XCTest
@testable import NVDSideloadCore

/// Test M3 — Đăng nhập + Anisette + Chứng chỉ.
/// CHƯA CHẠY ĐƯỢC trên VM Linux (không có Swift) — chạy bằng `swift test` trên Mac.
final class AuthTests: XCTestCase {
    private let account = NVDAppleAccount(
        name: "Kỹ thuật SCN", email: "test1@example.com",
        teamID: "ABCDE12345", isFreeAccount: true)

    // MARK: - Fake

    final class FakeAnisetteService: NVDAnisetteService {
        /// Server nào thì fail (để test failover), server nào thì thành công.
        var failingServers: Set<String> = []
        var attemptedServers: [String] = []

        func fetchAnisetteData() async throws -> NVDAnisetteData {
            throw NVDAnisetteFailover.FailoverError.allServersFailed(serversTried: 0)
        }
    }

    final class FakeAuthService: NVDAppleAuthService {
        var signInError: NVDAuthError?
        var submitError: NVDAuthError?
        var account: NVDAppleAccount
        var signInCallCount = 0
        var submitCallCount = 0

        init(account: NVDAppleAccount) { self.account = account }

        func signIn(email: String, password: String,
                    anisette: NVDAnisetteData) async throws -> NVDAppleAccount {
            signInCallCount += 1
            if let signInError { throw signInError }
            return account
        }

        func submitTwoFactorCode(_ code: String) async throws -> NVDAppleAccount {
            submitCallCount += 1
            if let submitError { throw submitError }
            return account
        }
    }

    final class FakeCertificatesService: NVDCertificatesService {
        var certificates: [NVDCertificateInfo] = []
        var createResult: NVDCertificateInfo?
        var createError: NVDCertificateError?
        var listCallCount = 0
        var createCallCount = 0
        var revokeCallCount = 0
        var revokedSerials: [String] = []

        func listCertificates(account: NVDAppleAccount) async throws -> [NVDCertificateInfo] {
            listCallCount += 1
            return certificates
        }

        func createCertificate(account: NVDAppleAccount,
                               deviceName: String) async throws -> NVDCertificateInfo {
            createCallCount += 1
            if let createError { throw createError }
            let cert = createResult ?? NVDCertificateInfo(
                name: NVDCertificateInfo.newCertificateName(deviceName: deviceName),
                serialNumber: "1111", expirationDate: Date().addingTimeInterval(365 * 86400),
                hasPrivateKeyOnDevice: true)
            return cert
        }

        func revokeCertificate(_ certificate: NVDCertificateInfo,
                               account: NVDAppleAccount) async throws {
            revokeCallCount += 1
            revokedSerials.append(certificate.serialNumber)
        }
    }

    private func makeSignInUseCase(
        signInError: NVDAuthError? = nil,
        submitError: NVDAuthError? = nil
    ) -> (NVDSignInUseCase, FakeAuthService) {
        let auth = FakeAuthService(account: account)
        auth.signInError = signInError
        auth.submitError = submitError
        let anisette = NVDAnisetteFailover(fetcher: { server in
            NVDAnisetteData(deviceID: "11111111-2222-3333-4444-555555555555", serverURL: server)
        }, log: NVDDiagnosticsLog())
        let useCase = NVDSignInUseCase(
            authService: auth, anisetteService: anisette, log: NVDDiagnosticsLog())
        return (useCase, auth)
    }

    // MARK: - 2FA flow

    func testTwoFactorFlow() async throws {
        let (useCase, auth) = makeSignInUseCase(
            signInError: .twoFactorRequired(methods: [.trustedDevice, .sms]))
        do {
            _ = try await useCase.signIn(email: account.email, password: "mat-khau-dung")
            XCTFail("Phải throw .twoFactorRequired")
        } catch let error as NVDAuthError {
            XCTAssertEqual(error, .twoFactorRequired(methods: [.trustedDevice, .sms]))
        }
        XCTAssertEqual(useCase.pendingTwoFactorMethods, [.trustedDevice, .sms])
        let signedIn = try await useCase.submitTwoFactorCode("123456")
        XCTAssertEqual(signedIn, account)
        XCTAssertEqual(auth.submitCallCount, 1)
        if case .signedIn(let acc) = useCase.state {
            XCTAssertEqual(acc, account)
        } else {
            XCTFail("State phải là .signedIn sau khi nhập mã đúng")
        }
    }

    func testWrongPasswordIsDistinctError() async {
        let (useCase, _) = makeSignInUseCase(signInError: .wrongPassword)
        do {
            _ = try await useCase.signIn(email: account.email, password: "mat-khau-sai")
            XCTFail("Phải throw .wrongPassword")
        } catch let error as NVDAuthError {
            XCTAssertEqual(error, .wrongPassword)
            XCTAssertNotEqual(error, .wrongTwoFactorCode)
        }
        if case .idle = useCase.state { } else {
            XCTFail("Sai mật khẩu thì state về .idle, không kẹt ở chờ 2FA")
        }
    }

    func testWrongTwoFactorCodeIsDistinctError() async throws {
        let (useCase, _) = makeSignInUseCase(
            signInError: .twoFactorRequired(methods: [.trustedDevice]),
            submitError: .wrongTwoFactorCode)
        XCTAssertThrowsError(try await useCase.signIn(email: account.email, password: "x"))
        do {
            _ = try await useCase.submitTwoFactorCode("000000")
            XCTFail("Phải throw .wrongTwoFactorCode")
        } catch let error as NVDAuthError {
            XCTAssertEqual(error, .wrongTwoFactorCode)
            XCTAssertNotEqual(error, .wrongPassword)
        }
    }

    func testAppleServerErrorIsDistinctError() async {
        let (useCase, _) = makeSignInUseCase(
            signInError: .appleServerError(message: "503"))
        do {
            _ = try await useCase.signIn(email: account.email, password: "x")
            XCTFail("Phải throw .appleServerError")
        } catch let error as NVDAuthError {
            XCTAssertEqual(error, .appleServerError(message: "503"))
        }
    }

    func testSubmitCodeWithoutTwoFactorStateThrows() async {
        let (useCase, auth) = makeSignInUseCase()
        do {
            _ = try await useCase.submitTwoFactorCode("123456")
            XCTFail("Gửi mã khi chưa tới bước 2FA phải throw")
        } catch let error as NVDAuthError {
            if case .unknown = error { } else {
                XCTFail("Phải là .unknown, nhận \(error)")
            }
        }
        XCTAssertEqual(auth.submitCallCount, 0)
    }

    // MARK: - Anisette failover

    func testAnisetteFailoverSucceedsOnLastServer() async throws {
        let servers = NVDAnisetteConfig.fallbackServers
        XCTAssertEqual(servers.count, 6)
        var attempted: [String] = []
        let failover = NVDAnisetteFailover(servers: servers, fetcher: { server in
            attempted.append(server)
            if server != servers.last {
                throw NSError(domain: "test", code: -1)
            }
            return NVDAnisetteData(deviceID: "DEVICE-ID", serverURL: server)
        }, log: NVDDiagnosticsLog())
        let data = try await failover.fetchAnisetteData()
        XCTAssertEqual(data.serverURL, servers.last)
        XCTAssertEqual(attempted.count, 6)
        XCTAssertEqual(attempted, servers)
    }

    func testAnisetteFailoverAllSixServersDead() async {
        let failover = NVDAnisetteFailover(fetcher: { _ in
            throw NSError(domain: "test", code: -1)
        }, log: NVDDiagnosticsLog())
        do {
            _ = try await failover.fetchAnisetteData()
            XCTFail("Chết hết 6 server phải throw")
        } catch let error as NVDAnisetteFailover.FailoverError {
            XCTAssertEqual(error, .allServersFailed(serversTried: 6))
        } catch {
            XCTFail("Phải là FailoverError.allServersFailed, nhận \(error)")
        }
    }

    func testSignInFailsDistinctlyWhenAnisetteDead() async {
        let auth = FakeAuthService(account: account)
        let deadAnisette = NVDAnisetteFailover(fetcher: { _ in
            throw NSError(domain: "test", code: -1)
        }, log: NVDDiagnosticsLog())
        let useCase = NVDSignInUseCase(
            authService: auth, anisetteService: deadAnisette, log: NVDDiagnosticsLog())
        do {
            _ = try await useCase.signIn(email: account.email, password: "x")
            XCTFail("Anisette chết hết phải throw .anisetteUnavailable")
        } catch let error as NVDAuthError {
            XCTAssertEqual(error, .anisetteUnavailable)
        }
        XCTAssertEqual(auth.signInCallCount, 0, "Anisette chết thì chưa chạm tới Apple")
    }

    // MARK: - Chứng chỉ

    func testCertificateNameUsesDeviceName() {
        XCTAssertEqual(
            NVDCertificateInfo.newCertificateName(deviceName: "iPhone 15 Pro"),
            "NVD Sideload - iPhone 15 Pro")
    }

    func testRevokeRunningAppCertificateIsBlocked() async {
        let service = FakeCertificatesService()
        let useCase = NVDCertificatesUseCase(service: service, log: NVDDiagnosticsLog())
        let running = NVDCertificateInfo(
            name: "NVD Sideload - iPhone 15 Pro", serialNumber: "388B",
            expirationDate: Date().addingTimeInterval(365 * 86400),
            hasPrivateKeyOnDevice: true, isRunningAppCertificate: true)
        XCTAssertFalse(NVDCertificatesUseCase.canRevoke(running))
        XCTAssertNotNil(NVDCertificatesUseCase.revokeDisabledReason(running))
        do {
            try await useCase.revokeCertificate(running, account: account)
            XCTFail("Thu hồi cert đang chạy app phải bị chặn")
        } catch let error as NVDCertificateError {
            XCTAssertEqual(error, .cannotRevokeRunningAppCertificate)
        }
        XCTAssertEqual(service.revokeCallCount, 0, "Bị chặn thì không gọi xuống portal")
    }

    func testRevokeOtherCertificateIsAllowed() async throws {
        let service = FakeCertificatesService()
        let useCase = NVDCertificatesUseCase(service: service, log: NVDDiagnosticsLog())
        let other = NVDCertificateInfo(
            name: "NVD Sideload - iPhone cũ", serialNumber: "9999",
            expirationDate: Date().addingTimeInterval(365 * 86400),
            hasPrivateKeyOnDevice: true, isRunningAppCertificate: false)
        XCTAssertTrue(NVDCertificatesUseCase.canRevoke(other))
        try await useCase.revokeCertificate(other, account: account)
        XCTAssertEqual(service.revokeCallCount, 1)
        XCTAssertEqual(service.revokedSerials, ["9999"])
    }

    func testMaximumCertificatesReportsPendingRequestClearly() {
        let error = NVDCertificateError.maximumCertificatesReached
        // Thông báo phải nói rõ pending request không liệt kê được.
        XCTAssertTrue(error.userMessage.contains("chờ xử lý"))
        XCTAssertTrue(error.userMessage.contains("không liệt kê được"))
    }

    func testCreateCertificateSetsActive() async throws {
        let service = FakeCertificatesService()
        let useCase = NVDCertificatesUseCase(service: service, log: NVDDiagnosticsLog())
        let created = try await useCase.createCertificate(
            account: account, deviceName: "iPhone 15 Pro")
        XCTAssertEqual(created.name, "NVD Sideload - iPhone 15 Pro")
        XCTAssertEqual(NVDActiveCertificate.activeSerialNumber(), created.serialNumber)
        XCTAssertTrue(NVDActiveCertificate.isActive(created))
        NVDActiveCertificate.clear()
    }

    func testListCertificatesReturnsCerts() async throws {
        let service = FakeCertificatesService()
        service.certificates = [NVDCertificateInfo(
            name: "NVD Sideload - iPhone 15 Pro", serialNumber: "1111",
            expirationDate: Date().addingTimeInterval(365 * 86400),
            hasPrivateKeyOnDevice: true)]
        let useCase = NVDCertificatesUseCase(service: service, log: NVDDiagnosticsLog())
        let certs = try await useCase.listCertificates(account: account)
        XCTAssertEqual(certs.count, 1)
        XCTAssertEqual(service.listCallCount, 1)
    }
}
