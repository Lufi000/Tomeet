import Foundation

/// 解锁只看「加入后过了几个七天」，与阅读进度无关。
struct PathSchedule: Equatable, Sendable {
    let bookCount: Int
    let joinedAt: Date
    let calendar: Calendar

    init(bookCount: Int, joinedAt: Date, calendar: Calendar = .current) {
        self.bookCount = bookCount
        self.joinedAt = joinedAt
        self.calendar = calendar
    }

    func unlockedBookCount(now: Date) -> Int {
        guard bookCount > 0 else { return 0 }
        let joinedDay = calendar.startOfDay(for: joinedAt)
        let nowDay = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: joinedDay, to: nowDay).day ?? 0
        let weeks = max(days, 0) / 7
        return min(bookCount, 1 + weeks)
    }

    func isUnlocked(bookAt index: Int, now: Date) -> Bool {
        index >= 0 && index < unlockedBookCount(now: now)
    }

    func currentWeek(now: Date) -> Int {
        unlockedBookCount(now: now)
    }

    func unlockDate(forBookAt index: Int) -> Date {
        calendar.date(byAdding: .day, value: max(index, 0) * 7, to: joinedAt) ?? joinedAt
    }
}