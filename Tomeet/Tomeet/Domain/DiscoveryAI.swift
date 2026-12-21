import Foundation

/// 模型推荐的一本书。可能不在本地书架里，所以只带书名 / 作者 / 理由 / 阶段。
struct AIRecommendation: Identifiable, Equatable, Codable, Sendable {
    let title: String
    let author: String
    let reason: String
    /// 书单中的阶段标签（如「入门」「进阶」「应用」），模型未返回时为 nil。
    let stage: String?

    init(title: String, author: String, reason: String, stage: String? = nil) {
        self.title = title
        self.author = author
        self.reason = reason
        self.stage = stage
    }

    var id: String {
        "\(Self.normalized(title))|\(Self.normalized(author))"
    }

    static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
    }
}

enum DiscoveryRecommendationError: Error {
    case unparsableResponse
}

/// 把模型回复解析成结构化的推荐卡片。容忍代码块与前后说明文字，
/// 缺字段 / 重复 / 空白的条目直接丢掉；一条都解析不出来时返回空数组，
/// 由调用方展示失败态（不再回落到规则引擎）。
enum AIRecommendationParser {
    private struct RawRecommendation: Decodable {
        let title: String
        let author: String
        let reason: String
        let stage: String?
    }

    static func parse(_ raw: String, limit: Int = DiscoveryPrompt.recommendationLimit) -> [AIRecommendation] {
        guard limit > 0 else { return [] }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }

        var searchStart = text.startIndex
        while let open = text[searchStart...].firstIndex(of: "[") {
            if let close = text[open...].lastIndex(of: "]"), open < close {
                let slice = text[open...close]
                if let entries = try? JSONDecoder().decode([RawRecommendation].self, from: Data(slice.utf8)) {
                    return clean(entries, limit: limit)
                }
            }
            searchStart = text.index(after: open)
        }
        return []
    }

    private static func clean(_ raw: [RawRecommendation], limit: Int) -> [AIRecommendation] {
        var seen = Set<String>()
        var out: [AIRecommendation] = []
        for entry in raw {
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let author = entry.author.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = entry.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !author.isEmpty, !reason.isEmpty else { continue }

            let key = "\(AIRecommendation.normalized(title))|\(AIRecommendation.normalized(author))"
            guard seen.insert(key).inserted else { continue }

            let rawStage = entry.stage?.trimmingCharacters(in: .whitespacesAndNewlines)
            let stage = (rawStage?.isEmpty ?? true) ? nil : rawStage
            out.append(AIRecommendation(title: title, author: author, reason: reason, stage: stage))
            if out.count >= limit { break }
        }
        return out
    }
}

/// 发现页推荐提示词。纯函数，方便单测；真正发给模型的就是这里拼出来的文本。
enum DiscoveryPrompt {
    static let recommendationLimit = 6

    static func userMessage(preference: DiscoveryPreference,
                            history: [DiscoveryHistoryItem],
                            themeNames: [String: String],
                            language: String,
                            limit: Int = recommendationLimit) -> String {
        var lines: [String] = [
            "Recommend \(limit) books for a reader using the Tomeet reading app.",
            "Turn the reader's request into a structured learning path: order the \(limit) books from beginner to advanced, starting with entry-level books and moving to deeper, more advanced ones.",
            "Use your own knowledge of real, published books. Do not invent titles or authors.",
            "Return only a JSON array of \(limit) objects (or fewer if you cannot find enough) and nothing else — no markdown, no code fences, no commentary.",
            "Each object must have exactly these string keys: \"title\", \"author\", \"reason\", \"stage\".",
            "The \"stage\" must be a short stage label in \(language) showing where the book sits in the learning path (for example 入门, 进阶, 应用 in Simplified Chinese; Beginner, Intermediate, Advanced in English).",
            "The \"reason\" must be one concise sentence written in \(language), personalized to this reader's preferences or reading history — explain the book's role in the learning path and specifically why it fits them.",
            ""
        ]

        lines.append("Reader profile:")
        let preferredThemes = preference.themes.sorted().map { themeLabel($0, names: themeNames) }
        if preferredThemes.isEmpty {
            lines.append("- Preferred themes: none specified")
        } else {
            lines.append("- Preferred themes: \(preferredThemes.joined(separator: ", "))")
        }
        if preference.includePublicDomain != preference.includeUploads {
            lines.append(preference.includePublicDomain
                ? "- Prefer public-domain / classic books."
                : "- Prefer contemporary books that are not public domain.")
        }
        let query = preference.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            lines.append("- Learning request (the primary basis for the recommendations): \(query)")
        }
        if let maxMinutes = preference.maxMinutes {
            lines.append("- Maximum reading time: about \(maxMinutes) minutes")
        }
        if history.isEmpty {
            lines.append("- Reading history: none yet")
        } else {
            let started = history.map { item -> String in
                let themes = item.themes.map { themeLabel($0, names: themeNames) }
                let suffix = themes.isEmpty ? "" : " (themes: \(themes.joined(separator: ", ")))"
                return "\"\(item.title)\"\(suffix)"
            }
            lines.append("- Books already started (do not recommend these again): \(started.joined(separator: "; "))")
        }

        if !query.isEmpty {
            lines.append("")
            lines.append("Build the book list around the learning request \"\(query)\". The books must be relevant to that request even when no preferred themes are selected, and the list must read as an ordered path from beginner to advanced.")
        }

        lines.append("")
        lines.append("Output schema example: [{\"title\": \"Book title\", \"author\": \"Author name\", \"stage\": \"Beginner\", \"reason\": \"One personalized sentence in \(language) explaining its role in the learning path.\"}]")
        return lines.joined(separator: "\n")
    }

    /// 缓存键：偏好 / 历史 / 语言 / 条数任一变化都视为新请求。
    static func cacheKey(preference: DiscoveryPreference,
                         history: [DiscoveryHistoryItem],
                         language: String,
                         limit: Int) -> String {
        let themes = preference.themes.sorted().joined(separator: ",")
        let query = preference.query.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
        let maxMinutes = preference.maxMinutes.map(String.init) ?? "-"
        let historyPart = history
            .map { "\($0.bookID.uuidString)|\($0.title)|\($0.themes.sorted().joined(separator: ","))" }
            .sorted()
            .joined(separator: ";")
        return "themes=\(themes)&publicDomain=\(preference.includePublicDomain)&uploads=\(preference.includeUploads)&maxMinutes=\(maxMinutes)&query=\(query)&history=\(historyPart)&language=\(language)&limit=\(limit)"
    }

    static func currentReplyLanguage() -> String {
        let code: String
        switch AppLanguage.current {
        case .system:
            code = Locale.preferredLanguages.first ?? "en"
        case .english: code = "en"
        case .simplifiedChinese: code = "zh-Hans"
        case .traditionalChinese: code = "zh-Hant"
        case .japanese: code = "ja"
        case .korean: code = "ko"
        }
        if code.hasPrefix("zh-Hant") || code.hasPrefix("zh-TW") || code.hasPrefix("zh-HK") || code.hasPrefix("zh-MO") {
            return "Traditional Chinese (zh-Hant)"
        }
        if code.hasPrefix("zh") { return "Simplified Chinese (zh-Hans)" }
        if code.hasPrefix("ja") { return "Japanese (ja)" }
        if code.hasPrefix("ko") { return "Korean (ko)" }
        return "English (en)"
    }

    private static func themeLabel(_ id: String, names: [String: String]) -> String {
        if let name = names[id], !name.isEmpty { return name }
        return id
    }

#if DEBUG
    /// 仅供截图 / 真机诊断：`--ui-snapshot-discover-live` 用这句中文 query 走真实请求。
    static let liveSnapshotQuery = "如何系统性的学习英文"
#endif
}
