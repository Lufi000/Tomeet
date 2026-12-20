import Foundation
import NaturalLanguage

/// Languages offered as translation targets. Raw values match `AppLanguage.supportedCodes`.
enum TranslationLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case japanese = "ja"
    case korean = "ko"

    var id: String { rawValue }

    /// Display name in the language's own script, matching `AppLanguage`.
    var displayName: String {
        switch self {
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        case .traditionalChinese: "繁體中文"
        case .japanese: "日本語"
        case .korean: "한국어"
        }
    }

    /// English name used inside the translation prompt.
    var promptName: String {
        switch self {
        case .english: "English"
        case .simplifiedChinese: "Simplified Chinese"
        case .traditionalChinese: "Traditional Chinese"
        case .japanese: "Japanese"
        case .korean: "Korean"
        }
    }
}

/// Source language inferred from the selected text; the user never picks it.
struct DetectedLanguage: Equatable, Sendable {
    let code: String
    let displayName: String
    let promptName: String

    static func detect(in text: String) -> DetectedLanguage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        guard let dominant = recognizer.dominantLanguage else { return nil }
        let code = dominant.rawValue
        let supported = TranslationLanguage(rawValue: code)
        let englishName = Locale(identifier: "en").localizedString(forIdentifier: code) ?? code
        return DetectedLanguage(
            code: code,
            displayName: supported?.displayName
                ?? Locale.current.localizedString(forIdentifier: code)
                ?? englishName,
            promptName: supported?.promptName ?? englishName
        )
    }
}

/// Persists the target language across translations and launches.
enum TranslationPreferences {
    static let targetLanguageKey = "translation.targetLanguage"

    static func targetLanguage(in defaults: UserDefaults = .standard) -> TranslationLanguage? {
        defaults.string(forKey: targetLanguageKey).flatMap(TranslationLanguage.init(rawValue:))
    }

    static func setTargetLanguage(_ language: TranslationLanguage, in defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: targetLanguageKey)
    }
}

/// Builds a translation-only request for the existing chat backend.
enum TranslationPrompt {
    static func make(
        selectedText: String,
        source: DetectedLanguage?,
        target: TranslationLanguage
    ) -> String {
        let sourcePart = source.map { " from \($0.promptName)" } ?? ""
        return """
        Translate only the selected word or phrase below\(sourcePart) into \(target.promptName).
        Output only the translation in \(target.promptName), with no explanation, notes, or quotation marks.
        Translate only the selected text; do not add or translate any surrounding text.

        Selected text:
        \(selectedText)
        """
    }
}
