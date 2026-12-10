import XCTest
@testable import NVDSideloadCore

final class NVDSideloadCoreTests: XCTestCase {
    func testRealUDIDFormats() {
        XCTAssertTrue(NVDUDID.isRealUDID("12345678-1234567890ABCDEF"))
        XCTAssertTrue(NVDUDID.isRealUDID("0123456789abcdef0123456789abcdef01234567"))
        XCTAssertFalse(NVDUDID.isRealUDID("11111111-2222-3333-4444-555555555555")) // UUID Anisette
        XCTAssertFalse(NVDUDID.isRealUDID("11111111222233334444555555555555"))
        XCTAssertTrue(NVDUDID.isUUID("11111111-2222-3333-4444-555555555555"))
    }

    func testPairingFileLockdownHasUDID() throws {
        let dict: [String: Any] = ["UDID": "12345678-1234567890ABCDEF",
                                   "EscrowBag": Data([1, 2, 3])]
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        let parsed = NVDPairingFile.parse(data: data)
        XCTAssertEqual(parsed?.kind, .lockdown)
        XCTAssertEqual(parsed?.udid, "12345678-1234567890ABCDEF")
    }

    func testPairingFileRPHasNoUDID() throws {
        let dict: [String: Any] = ["identifier": "11111111-2222-3333-4444-555555555555",
                                   "private_key": Data([1]),
                                   "public_key": Data([2])]
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        let parsed = NVDPairingFile.parse(data: data)
        XCTAssertEqual(parsed?.kind, .remotePairing)
        XCTAssertNil(parsed?.udid)
        XCTAssertEqual(parsed?.identifier, "11111111-2222-3333-4444-555555555555")
    }

    func testLoopbackAddressOnlyAccepts10_7() {
        XCTAssertEqual(NVDVPN.displayLoopbackAddress(for: "10.7.0.1"), "10.7.0.1")
        XCTAssertEqual(NVDVPN.displayLoopbackAddress(for: "192.168.100.186"), "10.7.0.1")
        XCTAssertEqual(NVDVPN.displayLoopbackAddress(for: nil), "10.7.0.1")
    }

    func testAnisetteConfig() {
        XCTAssertEqual(NVDAnisetteConfig.defaultServer, "https://mac-ani.jkcoxson.com")
        XCTAssertEqual(NVDAnisetteConfig.clientInfoHeader, "Mac OS X;")
        XCTAssertTrue(NVDAnisetteConfig.fallbackServers.count == 6)
        XCTAssertTrue(NVDAnisetteConfig.isValidServerURL("https://mac-ani.jkcoxson.com"))
        XCTAssertFalse(NVDAnisetteConfig.isValidServerURL("http://mac-ani.jkcoxson.com"))
    }

    func testDiagnosticsRedaction() {
        let msg = "UDID 12345678-1234567890ABCDEF user test1@example.com ok"
        let out = NVDDiagnosticsLog.redacted(msg)
        XCTAssertFalse(out.contains("12345678"))
        XCTAssertFalse(out.contains("test1@example.com"))
        XCTAssertTrue(out.contains("***UDID***"))
        XCTAssertTrue(out.contains("***EMAIL***"))
    }

    func testCertificateName() {
        XCTAssertEqual(NVDCertificateInfo.newCertificateName(deviceName: "Mít Dũng's iPhone"),
                       "NVD Sideload - Mít Dũng's iPhone")
    }

    func testExpiredDisplayIgnoresDistantFuture() {
        let app = NVDInstalledApp(name: "NVD Sideload", bundleIdentifier: "com.NVD.sideload",
                                  version: "2.0", expirationDate: .distantFuture)
        XCTAssertFalse(app.isExpiredForDisplay)
    }
}
