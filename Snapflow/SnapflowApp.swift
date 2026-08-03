import SwiftUI

@main
struct SnapflowApp: App {
    @AppStorage(AppLanguage.storedKey) private var languageRaw = AppLanguage.system.rawValue

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(\.locale, AppLanguage(rawValue: languageRaw)?.locale ?? .current)
                .tint(.flowBlue)
        }
    }
}
