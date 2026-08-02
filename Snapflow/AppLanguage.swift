import SwiftUI

extension Color {
    static let flowBlue = Color(red: 40 / 255, green: 120 / 255, blue: 1)
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHans = "zh-Hans"
    case en

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: AppLanguage.localize("Follow System")
        case .zhHans: "简体中文"
        case .en: "English"
        }
    }

    var locale: Locale {
        switch self {
        case .system: Locale.current
        case .zhHans: Locale(identifier: "zh-Hans")
        case .en: Locale(identifier: "en")
        }
    }

    static let storedKey = "appLanguage"

    static var current: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: storedKey) ?? "") ?? .system
    }

    /// Resolves a localized string for the currently selected language.
    /// The key is the English text itself (source language); when the selected
    /// language is English it is returned as-is. Falls back to English when a
    /// translation is unavailable for the active language.
    static func localize(_ key: String) -> String {
        localize(key, using: current)
    }

    /// Resolves a localized string for an explicit language.
    static func localize(_ key: String, using language: AppLanguage) -> String {
        switch language {
        case .en:
            return key
        case .zhHans:
            return lookup(key, lproj: "zh-Hans") ?? key
        case .system:
            if Locale.current.language.languageCode?.identifier == "zh" {
                return lookup(key, lproj: "zh-Hans") ?? key
            }
            return key
        }
    }

    /// Looks up a key in the given lproj bundle. Returns nil when the
    /// translation is absent, so the caller can fall back to English.
    private static func lookup(_ key: String, lproj: String) -> String? {
        guard let path = Bundle.main.path(forResource: lproj, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            return nil
        }
        let resolved = bundle.localizedString(forKey: key, value: nil, table: nil)
        // Bundle falls back to the key itself when missing; treat that as absent.
        return resolved == key ? nil : resolved
    }
}
