import AppIntents

/// Đăng ký App Shortcut "Gia hạn ngay" để Phím tắt gọi được đúng tên này.
/// Automation 23:55 của anh (04:48 10/12/2026) gọi action "Gia hạn ngay"
/// của NVD Sideload — phải khớp đúng tên hiển thị này, không đổi tên.
struct NVDAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NVDRefreshAllAppsIntent(),
            phrases: ["Gia hạn ngay"])
    }
}
