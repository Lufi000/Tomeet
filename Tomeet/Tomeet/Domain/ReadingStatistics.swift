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

/// 统计口径的纯函数与通用布局下限。
///
/// **高度不在这里**：成长页的累计高度与尺子的书脊厚度只由
/// `Features/Growth/Domain/ReadingMetrics.swift` 的厚度函数定义，
/// 两处必须同源，避免同一个数字讲出两个故事。
enum ReadingStats {
    /// HIG 最小可点区域。Growth / Ruler / Journal 共用，避免各写一个 44。
    static let minimumHitTarget: CGFloat = 44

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
        if minutes < 60 { return String(localized: "\(minutes) min") }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0
            ? String(localized: "\(hours) h")
            : String(localized: "\(hours) h \(rest) min")
    }
}