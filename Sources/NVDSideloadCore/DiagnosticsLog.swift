import Foundation

/// Log chẩn đoán — có từ bản đầu (bài học lớn nhất của dãy 1.2).
/// Ring buffer 500 dòng + ghi file xoay vòng 1 MB.
/// KHÔNG ghi UDID thật / email / token vào bản xuất — che bằng "***" khi xuất.
public final class NVDDiagnosticsLog: @unchecked Sendable {
    public enum Category: String, CaseIterable {
        case tunnel, pairing, sign, refresh, auth, general
    }

    public struct Entry: Equatable {
        public let date: Date
        public let category: Category
        public let message: String
    }

    public static let shared = NVDDiagnosticsLog()

    private let lock = NSLock()
    private var entries: [Entry] = []
    private let maxEntries = 500

    public var logFileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("NVD-Diagnostics.log")
    }

    public func log(_ category: Category, _ message: String) {
        let entry = Entry(date: Date(), category: category, message: message)
        lock.lock()
        entries.append(entry)
        if entries.count > maxEntries { entries.removeFirst(entries.count - maxEntries) }
        lock.unlock()
        appendToFile(entry)
    }

    public func entries(for category: Category? = nil) -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        guard let category else { return entries }
        return entries.filter { $0.category == category }
    }

    public func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
        if let url = logFileURL { try? FileManager.default.removeItem(at: url) }
    }

    /// Bản xuất cho người dùng gửi cho em — che thông tin nhạy cảm.
    public func exportText() -> String {
        let formatter = ISO8601DateFormatter()
        return entries.map { entry in
            "[\(formatter.string(from: entry.date))] [\(entry.category.rawValue)] \(Self.redacted(entry.message))"
        }.joined(separator: "\n")
    }

    /// Nạp lại log đã lưu trong file (tối đa 500 dòng cuối) vào bộ nhớ —
    /// để màn Nhật ký chẩn đoán vẫn xem được log từ lần mở app trước.
    /// File là nguồn sự thật (mọi `log()` đều ghi file ngay), nên thay thế
    /// toàn bộ buffer trong bộ nhớ; dòng nào không parse được thì bỏ qua.
    public func loadPersistedEntries() {
        guard let url = logFileURL,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        let parsed = lines.compactMap { Self.parseLogLine(String($0)) }
        lock.lock()
        entries = Array(parsed.suffix(maxEntries))
        lock.unlock()
    }

    /// Parse 1 dòng log dạng "[ISO8601] [category] message" (định dạng do
    /// `appendToFile` ghi). Trả nil nếu dòng không đúng định dạng.
    static func parseLogLine(_ line: String) -> Entry? {
        guard line.hasPrefix("["),
              let firstClose = line.firstIndex(of: "]") else { return nil }
        let dateString = String(line[line.index(after: line.startIndex)..<firstClose])
        let rest = line[line.index(after: firstClose)...]
        guard rest.hasPrefix(" ["),
              let secondClose = rest.firstIndex(of: "]") else { return nil }
        let categoryString = String(rest[rest.index(rest.startIndex, offsetBy: 2)..<secondClose])
        let messageStart = rest.index(after: secondClose)
        let message = messageStart < rest.endIndex
            ? String(rest[rest.index(after: messageStart)...]) : ""
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: dateString),
              let category = Category(rawValue: categoryString) else { return nil }
        return Entry(date: date, category: category, message: message)
    }

    /// Che UDID thật (40 hex / 8-16), email và token trong log xuất ra.
    public static func redacted(_ message: String) -> String {
        var out = message
        // UDID dạng 8-16.
        if let regex = try? NSRegularExpression(pattern: "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}") {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: "***UDID***")
        }
        // UDID dạng 40 hex.
        if let regex = try? NSRegularExpression(pattern: "\\b[0-9A-Fa-f]{40}\\b") {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: "***UDID***")
        }
        // Email.
        if let regex = try? NSRegularExpression(
            pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}") {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: "***EMAIL***")
        }
        // Token: "Bearer <token>", "token=<...>", "token": "<...>".
        if let regex = try? NSRegularExpression(pattern: "Bearer [A-Za-z0-9._~+/-]+") {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: "Bearer ***TOKEN***")
        }
        if let regex = try? NSRegularExpression(pattern: "token=[^&\\s\"']+") {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: "token=***TOKEN***")
        }
        if let regex = try? NSRegularExpression(pattern: "\"token\"\\s*:\\s*\"[^\"]*\"") {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                 withTemplate: "\"token\":\"***TOKEN***\"")
        }
        return out
    }

    private func appendToFile(_ entry: Entry) {
        guard let url = logFileURL else { return }
        let formatter = ISO8601DateFormatter()
        let line = "[\(formatter.string(from: entry.date))] [\(entry.category.rawValue)] \(entry.message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                // Xoay vòng 1 MB: file quá lớn thì ghi đè từ đầu.
                if let size = try? handle.seekToEnd(), size > 1_048_576 {
                    try? "".write(to: url, atomically: true, encoding: .utf8)
                }
                try? handle.seekToEnd()
                handle.write(data)
            }
        } else {
            try? data.write(to: url)
        }
    }
}
