import Foundation

/// 可被推荐的书的快照。Domain 不接触 SwiftData 的 `Book`。
struct DiscoverableBook: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let author: String
    let themes: [String]
    let summary: String?
    let isPublicDomain: Bool
    let estimatedMinutes: Int
}

struct DiscoveryPreference: Equatable, Sendable {
    var themes: Set<String> = []
    var includePublicDomain: Bool = true
    var includeUploads: Bool = true
    var maxMinutes: Int?
    var query: String = ""

    static let all = DiscoveryPreference()

    func admits(_ book: DiscoverableBook) -> Bool {
        if book.isPublicDomain && !includePublicDomain { return false }
        if !book.isPublicDomain && !includeUploads { return false }
        if let maxMinutes, book.estimatedMinutes > maxMinutes { return false }
        if !themes.isEmpty && themes.isDisjoint(with: Set(book.themes)) { return false }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let haystack = "\(book.title) \(book.author)".localizedLowercase
            if !haystack.contains(trimmed.localizedLowercase) { return false }
        }
        return true
    }
}

struct Recommendation: Identifiable, Equatable, Sendable {
    let bookID: UUID
    let reason: String

    var id: UUID { bookID }
}

/// 用户已经读过的书（用来解释“因为你读过…”），以及排除已开始的书。
struct DiscoveryHistoryItem: Equatable, Sendable {
    let bookID: UUID
    let title: String
    let themes: [String]
}

enum RecommendationEngine {
    /// 理由必须来自真实命中的字段：没有命中就说“来自公版书架”，不编造。
    static func recommend(candidates: [DiscoverableBook],
                          preference: DiscoveryPreference,
                          history: [DiscoveryHistoryItem],
                          themeNames: [String: String] = [:],
                          limit: Int = 6) -> [Recommendation] {
        let startedIDs = Set(history.map(\.bookID))
        let historyThemes = Set(history.flatMap(\.themes))

        let scored = candidates
            .filter { !startedIDs.contains($0.id) }
            .filter(preference.admits)
            .map { book -> (book: DiscoverableBook, score: Int, reason: String) in
                var score = 0
                var reasons: [String] = []

                if let match = history.first(where: { !$0.themes.isEmpty && !Set($0.themes).isDisjoint(with: Set(book.themes)) }) {
                    score += 3
                    reasons.append(String(localized: "Because you read \(match.title)"))
                }
                if !preference.themes.isEmpty, !preference.themes.isDisjoint(with: Set(book.themes)) {
                    score += 2
                    if let theme = book.themes.first(where: { preference.themes.contains($0) }) {
                        reasons.append(String(localized: "Same theme: \(themeNames[theme] ?? theme)"))
                    }
                }
                if book.estimatedMinutes > 0 && book.estimatedMinutes <= 240 {
                    score += 1
                    reasons.append(String(localized: "Short read: under 4 hours"))
                }
                if score == 0 {
                    reasons.append(
                        book.isPublicDomain
                            ? String(localized: "From the public-domain shelf")
                            : String(localized: "From your library")
                    )
                }
                // 主题交集越多越靠前，避免同分时按数据库顺序抖动。
                score += Set(book.themes).intersection(historyThemes).count
                return (book, score, reasons[0])
            }
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.book.title.localizedCaseInsensitiveCompare($1.book.title) == .orderedAscending
            }

        return scored.prefix(limit).map { Recommendation(bookID: $0.book.id, reason: $0.reason) }
    }
}