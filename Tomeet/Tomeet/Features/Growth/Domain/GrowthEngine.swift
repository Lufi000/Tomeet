import Foundation

/// 一条成就规则。目标值用 Double 表达，方便「厘米」与「本 / 篇」共用一个进度算法。
enum AchievementRule: Hashable, Sendable {
    case finishedBooks(Int)
    case height(Double)
    case reflections(Int)
    case ratings(Int)

    var target: Double {
        switch self {
        case .finishedBooks(let count), .reflections(let count), .ratings(let count):
            return Double(count)
        case .height(let cm):
            return cm
        }
    }

    var goalText: String {
        switch self {
        case .finishedBooks(let count):
            return String(localized: "Finish \(count) books")
        case .height(let cm):
            return String(localized: "Reach \(ReadingMetrics.centimetersText(cm)) cm of reading")
        case .reflections(let count):
            return String(localized: "Write \(count) reflections")
        case .ratings(let count):
            return String(localized: "Rate \(count) books")
        }
    }

    func remainingText(current: Double) -> String {
        let remaining = max(target - current, 0)
        switch self {
        case .finishedBooks:
            return String(localized: "\(Int(remaining.rounded(.up))) books to go")
        case .height:
            return String(localized: "\(ReadingMetrics.centimetersText(remaining)) cm to go")
        case .reflections:
            return String(localized: "\(Int(remaining.rounded(.up))) reflections to go")
        case .ratings:
            return String(localized: "\(Int(remaining.rounded(.up))) books to rate")
        }
    }
}

/// 动物形象全部用 SF Symbols，不引入任何第三方插画素材。
struct Animal: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let symbolName: String
    let rule: AchievementRule
}

enum AnimalCatalog {
    /// 解锁顺序固定，`nextGoal` 取其中第一个未解锁的。
    static let all: [Animal] = [
        Animal(id: "ant", name: String(localized: "Ant"), symbolName: "ant", rule: .finishedBooks(1)),
        Animal(id: "ladybug", name: String(localized: "Ladybug"), symbolName: "ladybug", rule: .height(10)),
        Animal(id: "bird", name: String(localized: "Bird"), symbolName: "bird", rule: .reflections(1)),
        Animal(id: "tortoise", name: String(localized: "Tortoise"), symbolName: "tortoise", rule: .height(40)),
        Animal(id: "hare", name: String(localized: "Hare"), symbolName: "hare", rule: .finishedBooks(6)),
        Animal(id: "fish", name: String(localized: "Fish"), symbolName: "fish", rule: .reflections(3)),
        Animal(id: "lizard", name: String(localized: "Lizard"), symbolName: "lizard", rule: .height(100)),
        Animal(id: "cat", name: String(localized: "Cat"), symbolName: "cat", rule: .ratings(5)),
    ]
}

struct GrowthTotals: Equatable, Sendable {
    var heightCM: Double = 0
    var finishedBooks: Int = 0
    var reflections: Int = 0
    var ratings: Int = 0

    func value(for rule: AchievementRule) -> Double {
        switch rule {
        case .height:
            return heightCM
        case .finishedBooks:
            return Double(finishedBooks)
        case .reflections:
            return Double(reflections)
        case .ratings:
            return Double(ratings)
        }
    }
}

struct UnlockedAnimal: Identifiable, Hashable, Sendable {
    let animal: Animal
    let unlockedDate: Date

    var id: String { animal.id }
}

struct NextGoal: Equatable, Sendable {
    let animal: Animal
    let current: Double

    var target: Double { animal.rule.target }
    var progress: Double {
        target > 0 ? min(max(current / target, 0), 1) : 1
    }
    var remainingText: String { animal.rule.remainingText(current: current) }
}

struct GrowthSnapshot: Equatable, Sendable {
    let totals: GrowthTotals
    let unlocked: [UnlockedAnimal]
    let nextGoal: NextGoal?
    let recent: [UnlockedAnimal]
}

/// 纯函数：同一份输入永远得到同一份快照，因此「重复解锁」天然不可能发生。
/// 不需要为解锁状态单独建表；主会话若要记录「已展示过的庆祝动画」，才需要持久化。
enum GrowthEngine {
    static func snapshot(for books: [GrowthBookInput]) -> GrowthSnapshot {
        let totals = totals(for: books)

        let unlocked = AnimalCatalog.all.compactMap { animal -> UnlockedAnimal? in
            guard let date = unlockDate(for: animal.rule, in: books) else { return nil }
            return UnlockedAnimal(animal: animal, unlockedDate: date)
        }

        let unlockedIDs = Set(unlocked.map(\.animal.id))
        let nextGoal = AnimalCatalog.all
            .first { !unlockedIDs.contains($0.id) }
            .map { NextGoal(animal: $0, current: totals.value(for: $0.rule)) }

        let recent = unlocked
            .sorted { $0.unlockedDate > $1.unlockedDate }
            .prefix(3)

        return GrowthSnapshot(
            totals: totals,
            unlocked: unlocked,
            nextGoal: nextGoal,
            recent: Array(recent)
        )
    }

    static func totals(for books: [GrowthBookInput]) -> GrowthTotals {
        GrowthTotals(
            heightCM: ReadingMetrics.totalHeightCM(books),
            finishedBooks: books.filter(\.isFinished).count,
            reflections: books.filter(\.hasReflection).count,
            ratings: books.filter { ($0.rating ?? 0) > 0 }.count
        )
    }

    /// 达到阈值那本书（或那篇读后感）的日期，就是动物搬进来的日子。
    private static func unlockDate(for rule: AchievementRule, in books: [GrowthBookInput]) -> Date? {
        var running = 0.0
        for event in events(for: rule, in: books) {
            running += event.amount
            if running >= rule.target - 0.000_001 {
                return event.date
            }
        }
        return nil
    }

    private static func events(for rule: AchievementRule, in books: [GrowthBookInput]) -> [RuleEvent] {
        let events: [RuleEvent]
        switch rule {
        case .height:
            events = books.filter(\.isFinished).map {
                RuleEvent(
                    date: $0.finishedDate ?? $0.addedDate,
                    amount: ReadingMetrics.thicknessCM(for: $0)
                )
            }
        case .finishedBooks:
            events = books.filter(\.isFinished).map {
                RuleEvent(date: $0.finishedDate ?? $0.addedDate, amount: 1)
            }
        case .reflections:
            events = books.filter(\.hasReflection).map {
                RuleEvent(date: engagementDate(for: $0), amount: 1)
            }
        case .ratings:
            events = books.filter { ($0.rating ?? 0) > 0 }.map {
                RuleEvent(date: engagementDate(for: $0), amount: 1)
            }
        }
        return events.sorted { $0.date < $1.date }
    }

    private static func engagementDate(for book: GrowthBookInput) -> Date {
        book.engagementDate ?? book.finishedDate ?? book.addedDate
    }

    private struct RuleEvent {
        let date: Date
        let amount: Double
    }
}