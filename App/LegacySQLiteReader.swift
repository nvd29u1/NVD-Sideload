import Foundation
import SQLite3

/// Reader DB cũ bằng sqlite3 trực tiếp — CHỈ ĐỌC, KHÔNG GHI.
/// File này chỉ biên dịch trong Xcode (module SQLite3 có sẵn trong SDK iOS);
/// không nằm trong target SwiftPM Foundation-only của NVDSideloadCore.
/// Giả định wiring Xcode như các file App/ khác ở M0 (cùng target với Core).
///
/// Vì sao đọc SQLite thẳng thay vì mở bằng Core Data: model cũ không được
/// copy (.momd) nên không có `NSManagedObjectModel` nào mở được store cũ
/// (Core Data từ chối model không khớp version hash). Đọc bảng Z_ là cách
/// duy nhất không cần model cũ mà vẫn chỉ-đọc.
/// Tên bảng/cột lấy từ model cũ "AltStore 18" (`AltStore.xcdatamodeld` trong
/// source cũ) + quy ước đặt tên của Core Data (bảng `Z<ENTITY>`, cột
/// `Z<ATTRIBUTE>` viết hoa; ngày lưu REAL = giây từ 2001-01-01).
/// Mỗi cột đều kiểm tra tồn tại bằng `PRAGMA table_info` trước khi SELECT —
/// schema lệch thì bỏ cột đó, không crash.
///
/// ⚠️ CHƯA KIỂM CHỨNG trên DB thật: chỉ kiểm chứng được khi mở file
/// NVDSideStore.sqlite thật trên máy (xem README §M1). Test tĩnh chạy cùng
/// câu SELECT này trên fixture SQLite mẫu.
public final class LegacySQLiteReader: LegacyDatabaseReader {
    public enum ReaderError: LocalizedError {
        case storeNotFound
        case openFailed(String)
        case queryFailed(String)

        public var errorDescription: String? {
            switch self {
            case .storeNotFound: return "Không tìm thấy file DB cũ."
            case .openFailed(let detail): return "Không mở được DB cũ: \(detail)"
            case .queryFailed(let detail): return "Không đọc được DB cũ: \(detail)"
            }
        }
    }

    public let storeURL: URL?
    public let appsDirectoryURL: URL?

    public init(storeURL: URL? = LegacyStoreLocator.existingStoreURL()) {
        self.storeURL = storeURL
        // Thư mục Apps của DB cũ: cùng gốc với DB (App Group, hoặc
        // Application Support khi App Group không đọc được).
        let fileManager = FileManager.default
        let groupURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: NVDStoreIdentity.appGroupIdentifier)
        let supportURL = fileManager.urls(for: .applicationSupportDirectory,
                                          in: .userDomainMask).first
        let base = groupURL ?? supportURL
        self.appsDirectoryURL = base?.appendingPathComponent("Apps", isDirectory: true)
    }

    // MARK: - LegacyDatabaseReader

    public func fetchInstalledAppRows() throws -> [LegacyDatabaseRow] {
        let db = try openReadOnly()
        defer { sqlite3_close(db) }
        let teamByPK = try teamRowsByPK(db)
        let appColumns = ["ZNAME", "ZVERSION", "ZBUILDVERSION", "ZBUNDLEIDENTIFIER",
                          "ZRESIGNEDBUNDLEIDENTIFIER", "ZEXPIRATIONDATE", "ZREFRESHEDDATE",
                          "ZISACTIVE", "ZSIGNINGACCOUNTID", "ZTEAM"]
        let present = try existingColumns(of: "ZINSTALLEDAPP", in: db, wanted: appColumns)
        guard present.contains("ZNAME"), present.contains("ZVERSION") else { return [] }
        var rows = try select(db, table: "ZINSTALLEDAPP", columns: present)
        // Join team bằng tay: ZTEAM là FK tới ZTEAM.Z_PK.
        for index in rows.indices {
            if let teamPK = rows[index]["ZTEAM"] as? NSNumber,
               let team = teamByPK[teamPK.intValue] {
                rows[index]["ZTEAM_IDENTIFIER"] = team["ZIDENTIFIER"]
                rows[index]["ZTEAM_TYPE"] = team["ZTYPE"]
            }
        }
        return rows
    }

    public func fetchAccountRows() throws -> [LegacyDatabaseRow] {
        let db = try openReadOnly()
        defer { sqlite3_close(db) }
        let accountColumns = ["ZAPPLEID", "ZIDENTIFIER", "ZFIRSTNAME", "ZLASTNAME",
                              "ZISACTIVEACCOUNT"]
        let present = try existingColumns(of: "ZACCOUNT", in: db, wanted: accountColumns)
        guard present.contains("ZAPPLEID") else { return [] }
        var rows = try select(db, table: "ZACCOUNT", columns: present)
        // Team của tài khoản: ZTEAM.ZACCOUNT là FK tới ZACCOUNT.Z_PK.
        // Ưu tiên team đang active (ZISACTIVETEAM = 1), không có thì lấy team đầu.
        let teams = try select(db, table: "ZTEAM",
                               columns: ["Z_PK", "ZIDENTIFIER", "ZTYPE", "ZISACTIVETEAM", "ZACCOUNT"])
        var teamByAccountPK: [Int: LegacyDatabaseRow] = [:]
        for team in teams {
            guard let accountPK = team["ZACCOUNT"] as? NSNumber else { continue }
            let key = accountPK.intValue
            let isActive = (team["ZISACTIVETEAM"] as? NSNumber)?.boolValue ?? false
            if teamByAccountPK[key] == nil || isActive {
                teamByAccountPK[key] = team
            }
        }
        for index in rows.indices {
            if let accountPK = rows[index]["Z_PK"] as? NSNumber,
               let team = teamByAccountPK[accountPK.intValue] {
                rows[index]["ZTEAM_IDENTIFIER"] = team["ZIDENTIFIER"]
                rows[index]["ZTEAM_TYPE"] = team["ZTYPE"]
                rows[index]["ZTEAM_ISACTIVETEAM"] = team["ZISACTIVETEAM"]
            }
        }
        return rows
    }

    // MARK: - SQLite chỉ-đọc

    /// Mở file ở chế độ CHỈ-ĐỌC — không bao giờ ghi vào DB cũ.
    private func openReadOnly() throws -> OpaquePointer {
        guard let path = storeURL?.path,
              FileManager.default.fileExists(atPath: path) else {
            throw ReaderError.storeNotFound
        }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
            let detail = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "không rõ"
            if let db { sqlite3_close(db) }
            throw ReaderError.openFailed(detail)
        }
        return db
    }

    private func tableExists(_ table: String, in db: OpaquePointer) throws -> Bool {
        let sql = "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw ReaderError.queryFailed("không prepare được sqlite_master")
        }
        defer { sqlite3_finalize(statement) }
        // SQLITE_TRANSIENT: sqlite copy chuỗi ngay, không giữ con trỏ tạm của Swift.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, table, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return false }
        return sqlite3_column_int(statement, 0) > 0
    }

    /// Chỉ giữ các cột thật sự có trong bảng (schema lệch thì bỏ cột, không crash).
    private func existingColumns(of table: String, in db: OpaquePointer,
                                 wanted: [String]) throws -> [String] {
        guard try tableExists(table, in: db) else { return [] }
        let sql = "PRAGMA table_info(\(table))"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw ReaderError.queryFailed("không PRAGMA được \(table)")
        }
        defer { sqlite3_finalize(statement) }
        var found = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) {
                found.insert(String(cString: name))
            }
        }
        return wanted.filter { found.contains($0) }
    }

    /// SELECT chỉ-đọc trên 1 bảng, trả về dict [tên cột -> giá trị].
    /// TEXT -> String, INTEGER/REAL -> NSNumber, NULL -> bỏ qua.
    private func select(_ db: OpaquePointer, table: String,
                        columns: [String]) throws -> [LegacyDatabaseRow] {
        // Z_PK luôn lấy để join quan hệ (không nằm trong danh sách cột gọi).
        var allColumns = columns
        if !allColumns.contains("Z_PK") { allColumns.insert("Z_PK", at: 0) }
        let sql = "SELECT \(allColumns.joined(separator: ", ")) FROM \(table)"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw ReaderError.queryFailed("không prepare được SELECT \(table)")
        }
        defer { sqlite3_finalize(statement) }
        var rows: [LegacyDatabaseRow] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: LegacyDatabaseRow = [:]
            for index in 0..<allColumns.count {
                let type = sqlite3_column_type(statement, Int32(index))
                switch type {
                case SQLITE_TEXT:
                    if let text = sqlite3_column_text(statement, Int32(index)) {
                        row[allColumns[index]] = String(cString: text)
                    }
                case SQLITE_INTEGER:
                    row[allColumns[index]] = NSNumber(value: sqlite3_column_int64(statement, Int32(index)))
                case SQLITE_FLOAT:
                    row[allColumns[index]] = NSNumber(value: sqlite3_column_double(statement, Int32(index)))
                default:
                    break // NULL/BLOB: bỏ qua, mapper coi như nil.
                }
            }
            rows.append(row)
        }
        return rows
    }

    private func teamRowsByPK(_ db: OpaquePointer) throws -> [Int: LegacyDatabaseRow] {
        let rows = try select(db, table: "ZTEAM",
                              columns: ["Z_PK", "ZIDENTIFIER", "ZTYPE"])
        var map: [Int: LegacyDatabaseRow] = [:]
        for row in rows {
            if let pk = row["Z_PK"] as? NSNumber { map[pk.intValue] = row }
        }
        return map
    }
}
