import Foundation
import QuotaBarCore
import UserNotifications

@MainActor
enum NotificationDelivery {
    private static var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    static func requestPermissionIfNeeded() {
        guard isBundledApp else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(_ events: [QuotaAlertEvent]) {
        guard isBundledApp, !events.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        for event in events {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.body
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: event.id,
                content: content,
                trigger: nil
            )
            center.add(request)
        }
    }
}
