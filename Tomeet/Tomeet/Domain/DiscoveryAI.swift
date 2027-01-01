import Foundation

/// 发现页的搜索请求，同时作为提示词与缓存键的输入。
struct DiscoveryPreference: Equatable, Sendable {
    var query: String = ""

    static let all = DiscoveryPreference()
}

/// 用户已经读过的书，用于告诉模型哪些书已经开始、不要重复推荐。
struct DiscoveryHistoryItem: Equatable, Sendable {
    let bookID: UUID
    let title: String
    let themes: [String]
}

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

/// 在上一轮书单基础上的追问调整（如「更入门一点」「换中文书」）。
/// `previous` 是用户当前看到的那份书单，作为修订上下文传给模型并计入缓存键。
struct DiscoveryRefinement: Equatable, Sendable {
    let instruction: String
    let previous: [AIRecommendation]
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
                            limit: Int = recommendationLimit,
                            refinement: DiscoveryRefinement? = nil) -> String {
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
        let query = preference.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            lines.append("- Learning request (the primary basis for the recommendations): \(query)")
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

        if let refinement {
            let instruction = refinement.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append("")
            lines.append("Revision request (important): revise the previous book list instead of starting from scratch. Return a complete revised list of \(limit) books ordered from beginner to advanced.")
            lines.append("Previous book list:")
            for (index, item) in refinement.previous.enumerated() {
                let stage = item.stage.map { " [stage: \($0)]" } ?? ""
                lines.append("\(index + 1). \"\(item.title)\" by \(item.author)\(stage)")
            }
            lines.append("Reader's adjustment request (the primary basis for the revision): \(instruction)")
            lines.append("Apply the adjustment to the whole path; do not return the previous list unchanged — the books, their order, or their stage labels must visibly change:")
            lines.append("- If the request asks for easier / more beginner-friendly books: lower the difficulty across the whole path, shift every stage label earlier, and replace the most advanced titles with more accessible, shorter books. Use only the first two stages of the scale (e.g. 入门 and 进阶 in Simplified Chinese; Beginner and Intermediate in English) and never the most advanced stages; the last book must be at the second stage or earlier.")
            lines.append("- If the request asks for books in a specific language: favor books and authors in that language.")
            lines.append("- If the request asks for a different direction: replace the path with a clearly different learning direction.")
            lines.append("- If the request says the reader finished a book: move the path forward from the next book.")
            lines.append("Keep the same JSON array schema, keep stage labels and reasons in \(language), and do not include books already started.")
        } else if !query.isEmpty {
            lines.append("")
            lines.append("Build the book list around the learning request \"\(query)\". The books must be relevant to that request, and the list must read as an ordered path from beginner to advanced.")
        }

        lines.append("")
        lines.append("Output schema example: [{\"title\": \"Book title\", \"author\": \"Author name\", \"stage\": \"Beginner\", \"reason\": \"One personalized sentence in \(language) explaining its role in the learning path.\"}]")
        return lines.joined(separator: "\n")
    }

    /// 缓存键：请求 / 历史 / 语言 / 条数任一变化都视为新请求；
    /// 追问还纳入上一轮书单指纹与追问指令，避免不同回合串缓存或重复扣配额。
    static func cacheKey(preference: DiscoveryPreference,
                         history: [DiscoveryHistoryItem],
                         language: String,
                         limit: Int,
                         refinement: DiscoveryRefinement? = nil) -> String {
        let query = preference.query.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
        let historyPart = history
            .map { "\($0.bookID.uuidString)|\($0.title)|\($0.themes.sorted().joined(separator: ","))" }
            .sorted()
            .joined(separator: ";")
        let base = "query=\(query)&history=\(historyPart)&language=\(language)&limit=\(limit)"
        guard let refinement else { return base }
        let instruction = refinement.instruction
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedLowercase
        let previous = refinement.previous
            .map { item -> String in
                let stage = item.stage?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "-"
                return "\(item.id)|\(stage)"
            }
            .joined(separator: ";")
        return "\(base)&refine=\(instruction)&previous=\(previous)"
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
