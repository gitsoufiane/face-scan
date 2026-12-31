import Foundation
import UserNotifications

/// One local message on the day of the next scan. It does not name the goal, because it shows on the locked screen.
enum GoalReminder {
    private static let id = "goal"

    /// False when the person does not allow messages.
    static func isAllowed() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    static func schedule(_ date: Date) async throws {
        cancel()
        guard date > .now else { return }
        let content = UNMutableNotificationContent()
        content.title = "Time for your next scan"
        content.body = "Use the same place and light as last time."
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }

    static func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }
}
