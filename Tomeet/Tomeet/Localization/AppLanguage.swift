import Foundation

/// Supported app languages.
///
/// Single source of truth for the in-app language picker and the String Catalog
/// guard: `supportedCodes` must match the localizations in `Localizable.xcstrings`.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case japanese = "ja"
    case korean = "ko"

    /// All concrete language codes supported by the catalog, excluding `.system`.
    static let supportedCodes: [String] = ["en", "zh-Hans", "zh-Hant", "ja", "ko"]

    private static let storageKey = "appLanguage"

    var id: String { rawValue }

    /// Display name in the language's own script so users can recognize it.
    var displayName: String {
        switch self {
        case .system: return String(localized: "Follow System")
        case .english: return "English"
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    /// Currently selected language, persisted across launches.
    static var current: AppLanguage {
        guard let raw = UserDefaults.standard.string(forKey: storageKey),
              let language = AppLanguage(rawValue: raw) else { return .system }
        return language
    }

    /// Persist the choice and override `AppleLanguages`; takes effect on next launch.
    static func select(_ language: AppLanguage) {
        let defaults = UserDefaults.standard
        if language == .system {
            defaults.removeObject(forKey: storageKey)
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set(language.rawValue, forKey: storageKey)
            defaults.set([language.rawValue], forKey: "AppleLanguages")
        }
    }
}
