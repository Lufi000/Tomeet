import Foundation

/// 生长的“动物”。解锁条件只取决于累计阅读分钟数 —— 一个数字，一个真相来源。
enum Animal: String, CaseIterable, Identifiable, Sendable {
    case sprout
    case snail
    case fox
    case owl
    case whale
    case elephant

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sprout:   return "Sprout"
        case .snail:    return "Snail"
        case .fox:      return "Fox"
        case .owl:      return "Owl"
        case .whale:    return "Whale"
        case .elephant: return "Elephant"
        }
    }

    var symbolName: String {
        switch self {
        case .sprout:   return "leaf"
        case .snail:    return "tortoise"
        case .fox:      return "hare"
        case .owl:      return "bird"
        case .whale:    return "fish"
        case .elephant: return "pawprint"
        }
    }

    var requiredMinutes: Int {
        switch self {
        case .sprout:   return 0
        case .snail:    return 60
        case .fox:      return 300
        case .owl:      return 900
        case .whale:    return 1_800
        case .elephant: return 3_600
        }
    }

    var summary: String {
        switch self {
        case .sprout:   return "Every shelf starts with one page."
        case .snail:    return "Slow is how reading works."
        case .fox:      return "You are finding your pace."
        case .owl:      return "A thousand quiet evenings."
        case .whale:    return "Deep water, long books."
        case .elephant: return "A library you can stand on."
        }
    }

    static func unlocked(totalMinutes: Int) -> [Animal] {
        allCases.filter { totalMinutes >= $0.requiredMinutes }
    }

    static func current(totalMinutes: Int) -> Animal? {
        unlocked(totalMinutes: totalMinutes).last
    }

    static func next(totalMinutes: Int) -> Animal? {
        allCases.first { totalMinutes < $0.requiredMinutes }
    }
}

/// 成就也是纯计算：没有“领取”按钮，也不需要一张事件表。
struct Achievement: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String
    let symbolName: String
    let isUnlocked: Bool
}

enum AchievementCatalog {
    static func all(statistics: ReadingStatistics) -> [Achievement] {
        [
            Achievement(
                id: "first-session",
                title: "First Page",
                detail: "Read for the first time.",
                symbolName: "book",
                isUnlocked: statistics.totalSeconds > 0
            ),
            Achievement(
                id: "streak-3",
                title: "Three Days Running",
                detail: "Read three days in a row.",
                symbolName: "flame",
                isUnlocked: statistics.streakDays >= 3
            ),
            Achievement(
                id: "finished-1",
                title: "The End",
                detail: "Finish a book.",
                symbolName: "checkmark.circle",
                isUnlocked: statistics.booksFinished >= 1
            ),
            Achievement(
                id: "ten-hours",
                title: "Ten Hours",
                detail: "Spend ten hours inside books.",
                symbolName: "clock",
                isUnlocked: statistics.totalSeconds >= 10 * 3_600
            ),
            Achievement(
                id: "five-books",
                title: "Five Books",
                detail: "Finish five books.",
                symbolName: "books.vertical",
                isUnlocked: statistics.booksFinished >= 5
            ),
        ]
    }
}

struct GrowthProfile: Equatable, Sendable {
    let statistics: ReadingStatistics
    let totalMinutes: Int
    let current: Animal
    let next: Animal?
    let progressToNext: Double
    let height: CGFloat

    static func make(statistics: ReadingStatistics) -> GrowthProfile {
        let minutes = statistics.totalSeconds / 60
        let current = Animal.current(totalMinutes: minutes) ?? .sprout
        let next = Animal.next(totalMinutes: minutes)
        let progress: Double
        if let next {
            let floorMinutes = current.requiredMinutes
            let span = max(next.requiredMinutes - floorMinutes, 1)
            progress = min(max(Double(minutes - floorMinutes) / Double(span), 0), 1)
        } else {
            progress = 1
        }
        let height = ReadingMetrics.height(forSeconds: statistics.totalSeconds, among: [statistics.totalSeconds])
        return GrowthProfile(
            statistics: statistics,
            totalMinutes: minutes,
            current: current,
            next: next,
            progressToNext: progress,
            height: height
        )
    }
}