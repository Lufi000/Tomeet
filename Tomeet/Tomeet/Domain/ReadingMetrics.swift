import CoreGraphics
import Foundation

/// 阅读统计的纯值，不依赖 SwiftData。Journal / Growth 都从这里取数。
struct ReadingStatistics: Equatable, Sendable {
    var totalSeconds: Int = 0
    var todaySeconds: Int = 0
    var streakDays: Int = 0
    var booksStarted: Int = 0
    var booksFinished: Int = 0
    var booksInLibrary: Int = 0
    var dailySeconds: [Date: Int] = [:]

    static let empty = ReadingStatistics()

    var totalMinutes: Int { totalSeconds / 60 }

    /// 指定日期区间（含起点、不含终点）的阅读时长。Journal 的周/月统计用它。
    func seconds(from start: Date, to end: Date) -> Int {
        dailySeconds.reduce(0) { total, entry in
            entry.key >= start && entry.key < end ? total + entry.value : total
        }
    }
}

/// 一本书累计被读/听了多久。Ruler 的每根书脊用它决定高度。
struct BookReadingTotal: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let author: String
    let seconds: Int

    var minutes: Int { seconds / 60 }
}

/// 书脊高度换算。Growth 的“成长高度”和 Ruler 的书脊必须来自同一个函数，
/// 否则同一份数据在两个页面会讲出两个故事。
enum ReadingMetrics {
    static let minimumHeight: CGFloat = 24
    static let maximumHeight: CGFloat = 220
    /// HIG 最小可点区域。Growth / Ruler / Journal 共用，避免各写一个 44。
    static let minimumHitTarget: CGFloat = 44
    /// Ruler 每根书脊占的列宽（含可点区域）。
    static let rulerColumnWidth: CGFloat = 72

    /// 平方根缩放：第一小时看得见，第一百小时也不会把其他书压成一条线。
    static func height(forSeconds seconds: Int, among all: [Int]) -> CGFloat {
        guard seconds > 0 else { return minimumHeight }
        let peak = max(all.max() ?? 0, seconds)
        guard peak > 0 else { return minimumHeight }
        let ratio = sqrt(Double(seconds) / Double(peak))
        return minimumHeight + CGFloat(ratio) * (maximumHeight - minimumHeight)
    }

    static func height(for total: BookReadingTotal, among all: [BookReadingTotal]) -> CGFloat {
        height(forSeconds: total.seconds, among: all.map(\.seconds))
    }

    /// 连续阅读天数。今天没读时从昨天往前数，避免上午打开 App 就显示 0。
    static func streak(endingAt now: Date,
                       calendar: Calendar = .current,
                       daily: [Date: Int]) -> Int {
        var day = calendar.startOfDay(for: now)
        if (daily[day] ?? 0) == 0 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        var count = 0
        while (daily[day] ?? 0) > 0 {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }

    /// "42 min" / "3 h 12 min"。零头不足 1 分钟按 1 分钟说，避免出现 "0 min"。
    static func durationText(seconds: Int) -> String {
        let minutes = max(seconds / 60, seconds > 0 ? 1 : 0)
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
}