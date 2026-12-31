#if os(iOS)
import Foundation

// Port từ SayoSign 1.3.1 (murk-sus, GPL-3.0, commit b152538 — "Add App Group
// entitlements support across signing, UI, and CLI"): model quản lý danh
// sách App Groups ở màn Ký IPA. Hồ sơ cấp phép là nguồn duy nhất cho phép
// dùng nhóm nào; nhóm gõ tay chưa được hồ sơ cho phép vẫn hiện trong danh
// sách để người dùng thấy lý do, nhưng không bao giờ vào `requested`.

struct AppGroupEntry: Identifiable, Equatable {
    let identifier: String
    var selected: Bool
    let authorized: Bool
    var id: String { identifier }
}

enum AppGroupAddIssue: Equatable {
    case invalidFormat
    case duplicate
    case unauthorized

    var message: String {
        switch self {
        case .invalidFormat:
            return L("Invalid App Group identifier. Use the form group.com.example.shared.")
        case .duplicate:
            return L("This App Group has already been added.")
        case .unauthorized:
            return L("This App Group is not authorized by the selected provisioning profile.")
        }
    }
}

/// The App Groups editor's state. The provisioning profile is the only source
/// of authorization; manually typed identifiers are shown as unauthorized but
/// can never become part of `requested`.
struct AppGroupsModel {
    private(set) var entries: [AppGroupEntry] = []
    private var authorized: Set<String> = []

    init(authorized groups: [String]) {
        let unique = Self.orderedUnique(groups)
        authorized = Set(unique)
        entries = unique.map { AppGroupEntry(identifier: $0, selected: true, authorized: true) }
    }

    var requested: [String] {
        entries.filter { $0.authorized && $0.selected }.map(\.identifier)
    }

    var hasUnauthorized: Bool {
        entries.contains { !$0.authorized }
    }

    var authorizedCount: Int {
        entries.filter(\.authorized).count
    }

    mutating func toggle(_ identifier: String) {
        guard let index = entries.firstIndex(where: { $0.identifier == identifier }),
              entries[index].authorized else { return }
        entries[index].selected.toggle()
    }

    mutating func remove(_ identifier: String) {
        entries.removeAll { $0.identifier == identifier }
    }

    /// Returns nil when the group was added and authorized. An unauthorized
    /// group is kept in the list so the user can see why it cannot be used,
    /// but it is never returned by `requested`.
    @discardableResult
    mutating func add(_ raw: String) -> AppGroupAddIssue? {
        let identifier = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidIdentifier(identifier) else { return .invalidFormat }
        guard !entries.contains(where: { $0.identifier == identifier }) else { return .duplicate }
        let isAuthorized = authorized.contains(identifier)
        entries.append(AppGroupEntry(identifier: identifier, selected: isAuthorized, authorized: isAuthorized))
        return isAuthorized ? nil : .unauthorized
    }

    static func isValidIdentifier(_ value: String) -> Bool {
        guard value.count > 6, value.count <= 255, value.hasPrefix("group."),
              !value.hasSuffix("."), !value.contains("..") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        return value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func orderedUnique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var output: [String] = []
        for value in values where !value.isEmpty && seen.insert(value).inserted {
            output.append(value)
        }
        return output
    }
}
#endif
