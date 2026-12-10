import Foundation

/// Import CHỈ-ĐỌC một lần từ DB Core Data cũ của app 1.2 sang model mới.
/// Nguồn sự thật (đọc từ source cũ `~/workspace/nvd-sideload-src/`, KHÔNG bịa):
///
/// - File store: `NVDSideStore.sqlite` (tên trong `AppConstants.swift` của
///   source cũ: `Database.name = "NVDSideStore"`, file `"\(name).sqlite"`),
///   tên file cũ `AltStore.sqlite`. Nằm trong
///   `<App Group>/Database/` hoặc `<Application Support>/Database/` khi App
///   Group không đọc được (xem `PersistentContainer.defaultDirectoryURL`).
/// - Model cũ: `AltStore.xcdatamodeld`, bản mới nhất "AltStore 18".
/// - Entity `InstalledApp`: bundleIdentifier, resignedBundleIdentifier, name,
///   version, buildVersion, expirationDate, refreshedDate, installedDate,
///   isActive, signingAccountID, certificateSerialNumber; quan hệ `team` -> Team.
/// - Entity `Account`: appleID, identifier, firstName, lastName,
///   isActiveAccount; quan hệ `teams` -> Team.
/// - Entity `Team`: identifier (teamID), name, type (Int16, khớp `TeamType`:
///   0 unknown, 1 organization, 2 individual, 3 free), isActiveTeam;
///   quan hệ `account` -> Account.
/// - Đường IPA đã lưu KHÔNG có trong DB cũ (chỉ tính từ thư mục):
///   `<sharedDir hoặc Application Support>/Apps/<resignedBundleIdentifier>/Refreshed.ipa`
///   (xem `InstalledApp.appsDirectoryURL` + `refreshedIPAURL` trong source cũ).
/// - DB cũ KHÔNG có entity chứng chỉ (chỉ có `certificateSerialNumber` trên
///   InstalledApp) nên chứng chỉ KHÔNG import — lấy từ portal ở M3.
///
/// Cách đọc: file SQLite mở CHỈ-ĐỌC, đọc trực tiếp bảng Z_ của Core Data
/// (quy ước đặt tên của Core Data: bảng `Z<ENTITY>`, cột `Z<ATTRIBUTE>` viết
/// hoa; ngày lưu dạng REAL = số giây từ 2001-01-01). KHÔNG copy model cũ
/// (.momd) và KHÔNG ghi gì vào DB cũ.
/// Reader thật dùng sqlite3 nằm ở `App/LegacySQLiteReader.swift` (chỉ Xcode
/// mới có module SQLite3); ở đây chỉ có protocol + mapper thuần để test được
/// trên SwiftPM.
///
/// Quy tắc chạy: 1 lần duy nhất (cờ UserDefaults), lỗi thì bỏ qua lặng lẽ +
/// ghi log, KHÔNG chặn app mở.
///
/// ⚠️ PHẦN CHƯA KIỂM CHỨNG: tên bảng/cột Z_ suy từ quy ước Core Data + tên
/// attribute thật trong model cũ; chỉ kiểm chứng được 100% khi mở DB thật
/// trên máy (xem README §M1). Fixture SQLite trong test tĩnh chỉ chứng minh
/// câu SELECT + mapper chạy đúng với schema đó.

// MARK: - Dữ liệu import (struct thuần, không Core Data)

public struct LegacyImportedApp: Equatable {
    public var name: String
    public var bundleIdentifier: String
    public var originalBundleIdentifier: String?
    public var version: String
    public var buildVersion: String?
    public var teamID: String?
    public var expirationDate: Date?
    public var refreshedDate: Date?
    public var storedIPAURL: String?
    public var isActive: Bool
    public var signingAccountID: UUID?
}

public struct LegacyImportedAccount: Equatable {
    public var email: String
    public var displayName: String
    public var teamID: String?
    public var accountType: NVDAccountType
    public var isDefault: Bool
}

// MARK: - Reader (chỉ đọc)

/// Một hàng DB cũ, dạng dict [tên cột Z_ -> giá trị]. Reader trả về dict để
/// mapper thuần test được mà không cần sqlite3.
public typealias LegacyDatabaseRow = [String: Any]

public protocol LegacyDatabaseReader {
    /// URL file DB cũ đã mở (để log, không ghi email/UDID).
    var storeURL: URL? { get }
    /// Các hàng `ZINSTALLEDAPP` + `ZTEAM` đã join sẵn theo mapper (xem SQL
    /// trong `App/LegacySQLiteReader.swift`).
    func fetchInstalledAppRows() throws -> [LegacyDatabaseRow]
    func fetchAccountRows() throws -> [LegacyDatabaseRow]
    /// Thư mục chứa `Apps/<bundleID>/Refreshed.ipa` của DB cũ.
    var appsDirectoryURL: URL? { get }
}

// MARK: - Vị trí DB cũ

public enum LegacyStoreLocator {
    public static let storeFileNames = ["NVDSideStore.sqlite", "AltStore.sqlite"]

    /// Các URL ứng viên theo thứ tự ưu tiên: App Group trước, sandbox riêng sau.
    public static func candidateStoreURLs(
        appGroupURL: URL?,
        applicationSupportURL: URL?
    ) -> [URL] {
        var urls: [URL] = []
        for base in [appGroupURL, applicationSupportURL].compactMap({ $0 }) {
            let dir = base.appendingPathComponent("Database", isDirectory: true)
            for name in storeFileNames {
                urls.append(dir.appendingPathComponent(name))
            }
        }
        return urls
    }

    /// URL file DB cũ đầu tiên còn tồn tại trên máy, nil nếu không có.
    public static func existingStoreURL() -> URL? {
        let fileManager = FileManager.default
        let appGroupURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: NVDStoreIdentity.appGroupIdentifier)
        let supportURL = fileManager.urls(for: .applicationSupportDirectory,
                                          in: .userDomainMask).first
        return candidateStoreURLs(appGroupURL: appGroupURL,
                                  applicationSupportURL: supportURL)
            .first { fileManager.fileExists(atPath: $0.path) }
    }
}

// MARK: - Mapper (thuần, test được)

public enum LegacyRowMapper {
    /// Core Data lưu Date dạng REAL = giây từ 2001-01-01 (reference date).
    public static func coreDataDate(_ value: Any?) -> Date? {
        if let number = value as? NSNumber {
            return Date(timeIntervalSinceReferenceDate: number.doubleValue)
        }
        if let date = value as? Date { return date }
        return nil
    }

    public static func boolValue(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? false
    }

    public static func stringValue(_ value: Any?) -> String? {
        value as? String
    }

    /// Map 1 hàng ZINSTALLEDAPP (+ cột team đã join: ZTEAM_IDENTIFIER,
    /// ZTEAM_NAME, ZTEAM_TYPE) sang struct mới.
    /// `appsDirectoryURL`: thư mục `Apps` của DB cũ — chỉ ghi `storedIPAURL`
    /// khi file `Refreshed.ipa` thật sự tồn tại (tránh đường dẫn chết).
    public static func mapApp(_ row: LegacyDatabaseRow,
                              appsDirectoryURL: URL? = nil) -> LegacyImportedApp? {
        guard let name = stringValue(row["ZNAME"]),
              let version = stringValue(row["ZVERSION"]) else { return nil }
        // Bundle ID đang cài là resignedBundleIdentifier; gốc giữ lại để đối chiếu.
        let resigned = stringValue(row["ZRESIGNEDBUNDLEIDENTIFIER"])
        let original = stringValue(row["ZBUNDLEIDENTIFIER"])
        guard let bundleIdentifier = resigned ?? original else { return nil }

        var storedIPAURL: String?
        if let appsDirectoryURL {
            let ipaURL = appsDirectoryURL
                .appendingPathComponent(bundleIdentifier, isDirectory: true)
                .appendingPathComponent("Refreshed.ipa")
            if FileManager.default.fileExists(atPath: ipaURL.path) {
                storedIPAURL = ipaURL.path
            }
        }

        let signingAccountID: UUID?
        if let raw = stringValue(row["ZSIGNINGACCOUNTID"]) {
            signingAccountID = UUID(uuidString: raw)
        } else {
            signingAccountID = nil
        }

        return LegacyImportedApp(
            name: name,
            bundleIdentifier: bundleIdentifier,
            originalBundleIdentifier: original,
            version: version,
            buildVersion: stringValue(row["ZBUILDVERSION"]),
            teamID: stringValue(row["ZTEAM_IDENTIFIER"]),
            expirationDate: coreDataDate(row["ZEXPIRATIONDATE"]),
            refreshedDate: coreDataDate(row["ZREFRESHEDDATE"]),
            storedIPAURL: storedIPAURL,
            isActive: boolValue(row["ZISACTIVE"]),
            signingAccountID: signingAccountID
        )
    }

    /// Map 1 hàng ZACCOUNT (+ cột team đã join: ZTEAM_IDENTIFIER, ZTEAM_TYPE,
    /// ZTEAM_ISACTIVETEAM) sang struct mới. Email KHÔNG log trực tiếp —
    /// caller dùng `maskedEmail` khi cần ghi log.
    public static func mapAccount(_ row: LegacyDatabaseRow) -> LegacyImportedAccount? {
        guard let email = stringValue(row["ZAPPLEID"]) else { return nil }
        let firstName = stringValue(row["ZFIRSTNAME"]) ?? ""
        let lastName = stringValue(row["ZLASTNAME"]) ?? ""
        let displayName = [firstName, lastName]
            .filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let teamTypeRaw = (row["ZTEAM_TYPE"] as? NSNumber)?.int16Value ?? 0
        return LegacyImportedAccount(
            email: email,
            displayName: displayName.isEmpty ? email : displayName,
            teamID: stringValue(row["ZTEAM_IDENTIFIER"]),
            accountType: NVDAccountType(rawValue: teamTypeRaw) ?? .unknown,
            isDefault: boolValue(row["ZISACTIVEACCOUNT"])
        )
    }
}

// MARK: - Importer (chạy 1 lần, lỗi thì bỏ qua + ghi log)

#if canImport(CoreData)
public enum LegacyImporter {
    public static let completedDefaultsKey = "NVD.LegacyImportCompleted.v1"

    public struct Result: Equatable {
        public var importedApps: Int
        public var importedAccounts: Int
        public var skipped: Bool // true khi đã import rồi hoặc không có DB cũ
    }

    /// Chạy import 1 lần. Không throw — mọi lỗi đều nuốt + ghi log, KHÔNG
    /// chặn app mở. Trả về số lượng đã import.
    @discardableResult
    public static func importIfNeeded(store: NVDStore,
                                      reader: LegacyDatabaseReader,
                                      defaults: UserDefaults = .standard) -> Result {
        if defaults.bool(forKey: completedDefaultsKey) {
            return Result(importedApps: 0, importedAccounts: 0, skipped: true)
        }
        do {
            let result = try importOnce(store: store, reader: reader)
            defaults.set(true, forKey: completedDefaultsKey)
            NVDDiagnosticsLog.shared.log(
                .general,
                "[import] Xong: \(result.importedApps) app, \(result.importedAccounts) tài khoản từ DB cũ.")
            return result
        } catch {
            // Lỗi thì bỏ qua lặng lẽ + ghi log, không chặn app mở.
            NVDDiagnosticsLog.shared.log(
                .general, "[import] Bỏ qua import DB cũ (lỗi đọc): \(error.localizedDescription)")
            defaults.set(true, forKey: completedDefaultsKey)
            return Result(importedApps: 0, importedAccounts: 0, skipped: true)
        }
    }

    private static func importOnce(store: NVDStore,
                                   reader: LegacyDatabaseReader) throws -> Result {
        let appRows = try reader.fetchInstalledAppRows()
        let accountRows = try reader.fetchAccountRows()

        var importedApps = 0
        for row in appRows {
            guard let app = LegacyRowMapper.mapApp(row, appsDirectoryURL: reader.appsDirectoryURL)
            else { continue }
            // Không ghi đè app đã có trong store mới (chạy lại sau lỗi giữa chừng).
            if store.app(withBundleIdentifier: app.bundleIdentifier) != nil { continue }
            let model = NVDInstalledApp(name: app.name, bundleIdentifier: app.bundleIdentifier,
                                        version: app.version,
                                        expirationDate: app.expirationDate,
                                        signingAccountID: app.signingAccountID,
                                        isActive: app.isActive)
            let entity = store.insertApp(model, teamID: app.teamID,
                                         refreshedDate: app.refreshedDate,
                                         storedIPAURL: app.storedIPAURL)
            entity.originalBundleIdentifier = app.originalBundleIdentifier
            entity.buildVersion = app.buildVersion
            importedApps += 1
        }
        store.save()

        var importedAccounts = 0
        for row in accountRows {
            guard let account = LegacyRowMapper.mapAccount(row) else { continue }
            if store.fetchAccounts().contains(where: { $0.email == account.email }) { continue }
            let model = NVDAppleAccount(name: account.displayName, email: account.email,
                                        teamID: account.teamID ?? "",
                                        isFreeAccount: account.accountType.isFree)
            _ = store.insertAccount(model, type: account.accountType,
                                    isDefault: account.isDefault)
            importedAccounts += 1
        }
        // Nếu DB cũ không đánh dấu tài khoản mặc định mà chỉ có 1 tài khoản thì lấy nó.
        if store.defaultAccount() == nil, let only = store.fetchAccounts().first,
           store.fetchAccounts().count == 1 {
            store.setDefaultAccount(id: only.id)
        }

        return Result(importedApps: importedApps, importedAccounts: importedAccounts,
                      skipped: false)
    }
}
#endif
