import XCTest
@testable import NVDSideloadCore

/// Test M1: model CRUD in-memory, import map với fixture, log filter/export.
/// Chạy bằng `swift test` trên macOS/Xcode (VM Linux không có Swift).
/// Phần Core Data cần `canImport(CoreData)`; phần mapper/log chạy được cả
/// trên Linux (Foundation-only).
final class NVDStoreTests: XCTestCase {

    // MARK: - Model + CRUD in-memory (cần Core Data)

    #if canImport(CoreData)
    func testModelHasThreeEntities() {
        let model = NVDStoreModel.buildModel()
        let names = Set(model.entities.compactMap { $0.name })
        XCTAssertEqual(names, ["NVDInstalledApp", "NVDAppleAccount", "NVDCertificate"])
        // Đủ thuộc tính theo brief cho từng entity.
        let appAttrs = Set(model.entities.first { $0.name == "NVDInstalledApp" }?
            .attributesByName.keys ?? [])
        for required in ["bundleIdentifier", "name", "version", "teamID",
                         "expirationDate", "refreshedDate", "storedIPAURL"] {
            XCTAssertTrue(appAttrs.contains(required), "Thiếu thuộc tính \(required)")
        }
        let accountAttrs = Set(model.entities.first { $0.name == "NVDAppleAccount" }?
            .attributesByName.keys ?? [])
        for required in ["email", "displayName", "teamID", "accountType", "isDefault"] {
            XCTAssertTrue(accountAttrs.contains(required), "Thiếu thuộc tính \(required)")
        }
        let certAttrs = Set(model.entities.first { $0.name == "NVDCertificate" }?
            .attributesByName.keys ?? [])
        for required in ["name", "serialNumber", "expirationDate", "hasPrivateKeyOnDevice"] {
            XCTAssertTrue(certAttrs.contains(required), "Thiếu thuộc tính \(required)")
        }
    }

    func testInstalledAppCRUDInMemory() {
        let store = NVDStore.makeInMemoryStore()
        XCTAssertTrue(store.fetchInstalledApps().isEmpty)

        let expiry = Date(timeIntervalSinceNow: 7 * 86400)
        let app = NVDInstalledApp(name: "NVD Files", bundleIdentifier: "com.NVD.files",
                                  version: "3.0.0", expirationDate: expiry)
        let entity = store.insertApp(app, teamID: "ABCDE12345",
                                     refreshedDate: Date(), storedIPAURL: "/tmp/Refreshed.ipa")
        XCTAssertEqual(store.fetchInstalledApps().count, 1)
        XCTAssertEqual(store.app(withBundleIdentifier: "com.NVD.files")?.teamID, "ABCDE12345")
        XCTAssertEqual(entity.toModel().name, "NVD Files")

        // Update: đổi version + hạn, không đổi teamID khi không truyền.
        var updated = app
        updated.version = "3.0.1"
        store.updateApp(updated)
        XCTAssertEqual(store.app(withBundleIdentifier: "com.NVD.files")?.version, "3.0.1")
        XCTAssertEqual(store.app(withBundleIdentifier: "com.NVD.files")?.teamID, "ABCDE12345")

        store.deleteApp(id: app.id)
        XCTAssertTrue(store.fetchInstalledApps().isEmpty)
    }

    func testAccountDefaultCRUDInMemory() {
        let store = NVDStore.makeInMemoryStore()
        let first = NVDAppleAccount(name: "Kỹ thuật SCN", email: "test1@example.com",
                                    teamID: "ABCDE12345", isFreeAccount: true)
        let second = NVDAppleAccount(name: "Tài khoản 2", email: "test2@example.com",
                                     teamID: "FGHIJ67890", isFreeAccount: true)
        store.insertAccount(first, type: .free, isDefault: true)
        store.insertAccount(second, type: .free, isDefault: false)
        XCTAssertEqual(store.defaultAccount()?.email, "test1@example.com")
        XCTAssertEqual(store.fetchAccounts().count, 2)

        // Chỉ 1 tài khoản mặc định: đổi mặc định thì tài khoản cũ hạ cờ.
        store.setDefaultAccount(id: second.id)
        XCTAssertEqual(store.defaultAccount()?.email, "test2@example.com")
        XCTAssertFalse(store.fetchAccounts().first { $0.id == first.id }?.isDefault ?? true)

        store.deleteAccount(id: second.id)
        XCTAssertEqual(store.fetchAccounts().count, 1)
        XCTAssertNil(store.defaultAccount())
    }

    func testCertificateCRUDInMemory() {
        let store = NVDStore.makeInMemoryStore()
        let cert = NVDCertificateInfo(name: "NVD Sideload - iPhone",
                                      serialNumber: "388B1234",
                                      expirationDate: Date(timeIntervalSinceNow: 365 * 86400),
                                      hasPrivateKeyOnDevice: true)
        store.insertCertificate(cert)
        XCTAssertEqual(store.fetchCertificates().count, 1)
        XCTAssertEqual(store.certificate(serialNumber: "388B1234")?.name,
                       "NVD Sideload - iPhone")
        XCTAssertTrue(store.certificate(serialNumber: "388B1234")?.toModel()
            .hasPrivateKeyOnDevice ?? false)

        store.deleteCertificate(id: cert.id)
        XCTAssertTrue(store.fetchCertificates().isEmpty)
    }
    #endif

    // MARK: - Import map với fixture (thuần, không cần Core Data)

    /// Fixture 1 hàng ZINSTALLEDAPP như reader sqlite3 trả về
    /// (TEXT -> String, REAL/INTEGER -> NSNumber).
    private func sampleAppRow(teamID: String? = "ABCDE12345") -> LegacyDatabaseRow {
        var row: LegacyDatabaseRow = [
            "ZNAME": "NVD Files",
            "ZVERSION": "3.0.0",
            "ZBUILDVERSION": "3",
            "ZBUNDLEIDENTIFIER": "com.NVD.files",
            "ZRESIGNEDBUNDLEIDENTIFIER": "com.NVD.files",
            // Ngày Core Data: giây từ 2001-01-01. 800.000.000 ≈ 2026-05-06.
            "ZEXPIRATIONDATE": NSNumber(value: 800_000_000.0),
            "ZREFRESHEDDATE": NSNumber(value: 799_400_000.0),
            "ZISACTIVE": NSNumber(value: true),
            "ZSIGNINGACCOUNTID": "11111111-2222-3333-4444-555555555555",
        ]
        if let teamID { row["ZTEAM_IDENTIFIER"] = teamID }
        return row
    }

    func testLegacyMapApp() {
        let app = LegacyRowMapper.mapApp(sampleAppRow())
        XCTAssertNotNil(app)
        XCTAssertEqual(app?.name, "NVD Files")
        XCTAssertEqual(app?.bundleIdentifier, "com.NVD.files")
        XCTAssertEqual(app?.version, "3.0.0")
        XCTAssertEqual(app?.buildVersion, "3")
        XCTAssertEqual(app?.teamID, "ABCDE12345")
        XCTAssertEqual(app?.expirationDate,
                       Date(timeIntervalSinceReferenceDate: 800_000_000))
        XCTAssertEqual(app?.refreshedDate,
                       Date(timeIntervalSinceReferenceDate: 799_400_000))
        XCTAssertTrue(app?.isActive ?? false)
        XCTAssertEqual(app?.signingAccountID?.uuidString,
                       "11111111-2222-3333-4444-555555555555")
        // Không có file IPA thật -> không ghi đường dẫn chết.
        XCTAssertNil(app?.storedIPAURL)
    }

    func testLegacyMapAppStoredIPAOnlyWhenFileExists() throws {
        // Fixture thư mục Apps/<bundleID>/Refreshed.ipa thật sự tồn tại.
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let appDir = temp.appendingPathComponent("Apps", isDirectory: true)
            .appendingPathComponent("com.NVD.files", isDirectory: true)
        try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        let ipaURL = appDir.appendingPathComponent("Refreshed.ipa")
        try Data().write(to: ipaURL)
        defer { try? FileManager.default.removeItem(at: temp) }

        let appsDir = temp.appendingPathComponent("Apps", isDirectory: true)
        let app = LegacyRowMapper.mapApp(sampleAppRow(), appsDirectoryURL: appsDir)
        XCTAssertEqual(app?.storedIPAURL, ipaURL.path)
    }

    func testLegacyMapAppMissingRequiredFieldsReturnsNil() {
        XCTAssertNil(LegacyRowMapper.mapApp(["ZVERSION": "1.0"])) // thiếu tên
        XCTAssertNil(LegacyRowMapper.mapApp(["ZNAME": "X"])) // thiếu version
        // Không có cả bundleIdentifier gốc lẫn resigned -> nil.
        XCTAssertNil(LegacyRowMapper.mapApp(["ZNAME": "X", "ZVERSION": "1.0"]))
    }

    func testLegacyMapAccount() {
        let row: LegacyDatabaseRow = [
            "ZAPPLEID": "test1@example.com",
            "ZFIRSTNAME": "Kỹ thuật",
            "ZLASTNAME": "SCN",
            "ZISACTIVEACCOUNT": NSNumber(value: true),
            "ZTEAM_IDENTIFIER": "ABCDE12345",
            "ZTEAM_TYPE": NSNumber(value: 3), // free
        ]
        let account = LegacyRowMapper.mapAccount(row)
        XCTAssertNotNil(account)
        XCTAssertEqual(account?.email, "test1@example.com")
        XCTAssertEqual(account?.displayName, "Kỹ thuật SCN")
        XCTAssertEqual(account?.teamID, "ABCDE12345")
        XCTAssertEqual(account?.accountType, .free)
        XCTAssertTrue(account?.isDefault ?? false)
    }

    func testLegacyMapAccountUnknownTeamType() {
        let row: LegacyDatabaseRow = [
            "ZAPPLEID": "a@b.co",
            "ZISACTIVEACCOUNT": NSNumber(value: false),
            "ZTEAM_TYPE": NSNumber(value: 99), // giá trị lạ -> .unknown
        ]
        XCTAssertEqual(LegacyRowMapper.mapAccount(row)?.accountType, .unknown)
        XCTAssertEqual(LegacyRowMapper.mapAccount(row)?.displayName, "a@b.co")
        XCTAssertNil(LegacyRowMapper.mapAccount(["ZAPPLEID": 123])) // email không phải String
    }

    func testLegacyCoreDataDate() {
        XCTAssertEqual(LegacyRowMapper.coreDataDate(NSNumber(value: 0)),
                       Date(timeIntervalSinceReferenceDate: 0))
        XCTAssertNil(LegacyRowMapper.coreDataDate(nil))
        XCTAssertNil(LegacyRowMapper.coreDataDate("800000000")) // String không phải ngày
    }

    func testLegacyStoreLocatorCandidates() {
        let group = URL(fileURLWithPath: "/group")
        let support = URL(fileURLWithPath: "/support")
        let urls = LegacyStoreLocator.candidateStoreURLs(appGroupURL: group,
                                                         applicationSupportURL: support)
        XCTAssertEqual(urls.count, 4)
        XCTAssertEqual(urls[0].path, "/group/Database/NVDSideStore.sqlite")
        XCTAssertEqual(urls[1].path, "/group/Database/AltStore.sqlite")
        XCTAssertEqual(urls[2].path, "/support/Database/NVDSideStore.sqlite")
        XCTAssertEqual(urls[3].path, "/support/Database/AltStore.sqlite")
        // Không có App Group thì chỉ còn 2 ứng viên ở sandbox riêng.
        XCTAssertEqual(LegacyStoreLocator.candidateStoreURLs(appGroupURL: nil,
                                                             applicationSupportURL: support).count, 2)
    }

    // MARK: - Log: lọc theo category + xuất che dữ liệu nhạy cảm

    func testLogFilterByCategory() {
        let log = NVDDiagnosticsLog()
        defer { log.clear() }
        log.log(.tunnel, "tunnel mở")
        log.log(.pairing, "ghép đôi xong")
        log.log(.sign, "ký xong")
        log.log(.refresh, "gia hạn xong")
        log.log(.auth, "đăng nhập xong")
        XCTAssertEqual(log.entries(for: .tunnel).count, 1)
        XCTAssertEqual(log.entries(for: .pairing).first?.message, "ghép đôi xong")
        XCTAssertEqual(log.entries(for: .sign).count, 1)
        XCTAssertEqual(log.entries(for: .refresh).count, 1)
        XCTAssertEqual(log.entries(for: .auth).count, 1)
        XCTAssertEqual(log.entries().count, 5)
    }

    func testLogExportRedactsUDIDEmailAndToken() {
        let log = NVDDiagnosticsLog()
        defer { log.clear() }
        log.log(.auth, "đăng nhập test1@example.com Bearer abc.def.ghi token=secret123")
        log.log(.tunnel, "UDID 12345678-1234567890ABCDEF đã kết nối")
        let exported = log.exportText()
        XCTAssertFalse(exported.contains("test1@example.com"))
        XCTAssertFalse(exported.contains("abc.def.ghi"))
        XCTAssertFalse(exported.contains("secret123"))
        XCTAssertFalse(exported.contains("12345678"))
        XCTAssertTrue(exported.contains("***EMAIL***"))
        XCTAssertTrue(exported.contains("***TOKEN***"))
        XCTAssertTrue(exported.contains("***UDID***"))
        // Category vẫn giữ nguyên để lọc khi đọc log xuất.
        XCTAssertTrue(exported.contains("[auth]"))
        XCTAssertTrue(exported.contains("[tunnel]"))
    }

    func testLogParseRoundTrip() {
        let formatter = ISO8601DateFormatter()
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let line = "[\(formatter.string(from: date))] [pairing] ghép đôi xong"
        let entry = NVDDiagnosticsLog.parseLogLine(line)
        XCTAssertNotNil(entry)
        XCTAssertEqual(entry?.category, .pairing)
        XCTAssertEqual(entry?.message, "ghép đôi xong")
        XCTAssertEqual(entry?.date, date)
        XCTAssertNil(NVDDiagnosticsLog.parseLogLine("dòng rác không đúng định dạng"))
        XCTAssertNil(NVDDiagnosticsLog.parseLogLine("[2026-01-01] [không rõ] x"))
    }

    func testMaskedEmail() {
        let account = NVDAppleAccount(name: "Kỹ thuật SCN",
                                      email: "test1@example.com",
                                      teamID: "ABCDE12345", isFreeAccount: true)
        XCTAssertEqual(account.maskedEmail, "ku***@gmail.com")
        XCTAssertFalse(account.maskedEmail.contains("test1"))
    }
}
