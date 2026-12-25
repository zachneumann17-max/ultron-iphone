import Foundation
import UserNotifications

/// Backup for timers. While the app is open Ultron speaks when a timer ends.
/// If the phone is locked or another app is in front, iOS shows a notification
/// with a sound instead, because the app itself cannot speak from the background.
final class Alerts {
    private let center = UNUserNotificationCenter.current()
    private let prefix = "ultron-timer-"

    func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Makes the pending notifications match the timers that are running.
    func sync(_ timers: [TimerItem], now: Date = Date()) {
        let wanted = timers.filter { $0.ends.timeIntervalSince(now) > 1 }
        center.getPendingNotificationRequests { [center, prefix] pending in
            let stale = pending.map { $0.identifier }.filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            for timer in wanted {
                let content = UNMutableNotificationContent()
                content.title = "Ultron"
                content.body = timer.label.isEmpty ? "Your timer is done." : "Timer done: \(timer.label)"
                content.sound = UNNotificationSound.default
                let trigger = UNTimeIntervalNotificationTrigger(
                    timeInterval: max(1, timer.ends.timeIntervalSince(Date())), repeats: false)
                center.add(UNNotificationRequest(identifier: prefix + timer.id, content: content, trigger: trigger))
            }
        }
    }
}
