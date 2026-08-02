import UserNotifications

/// Requests notification authorization and posts the "recording finished" alert
/// when a scroll session completes. The extension posts it; the main app uses
/// the same identifiers so tapping the notification opens the trim flow.
enum NotificationManager {

    static let sessionReadyCategory = "scrollSessionReady"
    static let sessionURLKey = "sessionURL"

    /// Requests authorization (called when the user starts the first scroll).
    static func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Registers the notification category once at launch.
    static func configureCategories() {
        let openAction = UNNotificationAction(
            identifier: "openSession",
            title: "Trim Recording",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: sessionReadyCategory,
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    /// Posts a notification that a recording finished and is ready to trim.
    /// - Parameter sessionURL: URL of the session directory (or movie).
    static func postSessionReady(url: URL) {
        let content = UNMutableNotificationContent()
        content.title = "Scroll capture finished"
        content.body = "Your recording is ready to trim. Tap to open."
        content.sound = .default
        content.categoryIdentifier = sessionReadyCategory
        content.userInfo[sessionURLKey] = url.absoluteString

        let request = UNNotificationRequest(
            identifier: "scrollSession.ready",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
