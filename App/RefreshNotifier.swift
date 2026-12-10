import Foundation

#if canImport(UserNotifications)
import UserNotifications
#endif

/// Thông báo hoàn tất gia hạn (App layer) — dùng UNUserNotificationCenter.
/// Lên lịch NGAY khi bắt đầu cài lại chính mình (cơ chế bản gốc §28 đã
/// đối chiếu): lúc app tự cài lại thì tiến trình có thể bị thay thế, nên
/// thông báo phải được đặt trước, không chờ tới lúc xong.
final class NVDUserNotificationRefreshNotifier: NVDRefreshNotifier {
    func scheduleCompletionNotification(title: String, body: String) {
#if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "NVD-Refresh-Completed-\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        center.add(request) { error in
            if let error {
                NVDDiagnosticsLog.shared.log(.refresh, "Lên lịch thông báo hoàn tất lỗi: \(error)")
            }
        }
#else
        NVDDiagnosticsLog.shared.log(.refresh, "Thông báo hoàn tất: \(title) — \(body)")
#endif
    }
}
