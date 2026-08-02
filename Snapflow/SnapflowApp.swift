import SwiftUI
import UserNotifications

@main
struct SnapflowApp: App {
    @AppStorage(AppLanguage.storedKey) private var languageRaw = AppLanguage.system.rawValue
    @StateObject private var notificationDelegate = NotificationDelegate()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(notificationDelegate)
                .environment(\.locale, AppLanguage(rawValue: languageRaw)?.locale ?? .current)
                .tint(.flowBlue)
        }
    }

    init() {
        NotificationManager.configureCategories()
    }
}

/// Bridges notification responses to HomeView via an environment object so a
/// tap on "recording finished" opens the trim page for that session.
@MainActor
final class NotificationDelegate: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var pendingSessionURL: URL?

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        .banner
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let urlString = response.notification.request.content.userInfo["sessionURL"] as? String,
           let url = URL(string: urlString) {
            MainActor.assumeIsolated {
                pendingSessionURL = url
            }
        }
        completionHandler()
    }
}
