import Foundation

/// 书上下文提示词的纯函数部分。服务层只负责传输，拼装在这里，
/// 这样“给模型看什么”可以单独测试。
enum PromptAssembly {
    static let excerptLimit = 1_200

    static func systemPrompt(bookTitle: String?,
                             author: String?,
                             summary: String?,
                             themes: [String] = [],
                             excerpt: String? = nil) -> String {
        var lines = [
            "You are Tomeet's reading companion.",
            "Answer in the same language the reader uses.",
            "Be concrete and brief. If the book does not contain the answer, say so instead of inventing it.",
        ]
        if let bookTitle, !bookTitle.isEmpty {
            var about = "The reader is reading \"\(bookTitle)\""
            if let author, !author.isEmpty { about += " by \(author)" }
            lines.append(about + ".")
        }
        if let summary, !summary.isEmpty {
            lines.append("Publisher summary: \(summary)")
        }
        if !themes.isEmpty {
            lines.append("Themes: \(themes.joined(separator: ", ")).")
        }
        if let excerpt, !excerpt.isEmpty {
            lines.append("Excerpt from the current chapter:\n---\n\(excerpt)\n---")
        }
        return lines.joined(separator: "\n")
    }

    /// 从全书纯文本里取当前位置附近的一段。没有位置就从开头取。
    /// 结尾按句号/换行收束，避免把半句话喂给模型。
    static func excerpt(from plainText: String,
                        aroundCharacterOffset offset: Int?,
                        limit: Int = excerptLimit) -> String {
        guard !plainText.isEmpty else { return "" }
        let characters = Array(plainText)
        let start: Int
        if let offset, offset > 0, offset < characters.count {
            start = max(offset - limit / 3, 0)
        } else {
            start = 0
        }
        let end = min(start + limit, characters.count)
        var slice = String(characters[start..<end])
        // 只在断点靠后时收束；否则开头一句短话会把整段砍没。
        if let lastBreak = slice.lastIndex(where: { $0 == "。" || $0 == "." || $0 == "\n" }),
           slice.distance(from: slice.startIndex, to: lastBreak) > slice.count / 2 {
            slice = String(slice[...lastBreak])
        }
        return slice.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把阅读位置 `"chapter:offset"` 解出章内字符偏移。
    static func characterOffset(from location: String?) -> Int? {
        guard let location, let colon = location.lastIndex(of: ":") else { return nil }
        return Int(location[location.index(after: colon)...])
    }
}