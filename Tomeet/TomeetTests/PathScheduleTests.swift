import Foundation
import Testing
@testable import Tomeet

@Suite("Path schedule")
struct PathScheduleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    @Test func joinDayUnlocksOnlyTheFirstBook() {
        let joined = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: calendar)

        #expect(schedule.unlockedBookCount(now: joined) == 1)
        #expect(schedule.isUnlocked(bookAt: 0, now: joined))
        #expect(!schedule.isUnlocked(bookAt: 1, now: joined))
        #expect(schedule.currentWeek(now: joined) == 1)
    }

    @Test func oneMoreBookPerCompletedWeek() {
        let joined = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: calendar)

        #expect(schedule.unlockedBookCount(now: calendar.date(byAdding: .day, value: 7, to: joined)!) == 2)
        #expect(schedule.unlockedBookCount(now: calendar.date(byAdding: .day, value: 21, to: joined)!) == 4)
        #expect(schedule.unlockedBookCount(now: calendar.date(byAdding: .day, value: 90, to: joined)!) == 4)
    }

    @Test func clockMovedBackwardsNeverLocksTheFirstBook() {
        let joined = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: calendar)
        let earlier = calendar.date(byAdding: .day, value: -30, to: joined)!

        #expect(schedule.unlockedBookCount(now: earlier) == 1)
    }

    @Test func sevenCalendarDaysCountAsOneWeekAcrossDST() {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let joined = pacific.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 12))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: pacific)
        let weekLater = pacific.date(byAdding: .day, value: 7, to: joined)!

        #expect(schedule.unlockedBookCount(now: weekLater) == 2)
    }

    @Test func unlockDateMatchesTheWeekBoundary() {
        let joined = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
        let schedule = PathSchedule(bookCount: 4, joinedAt: joined, calendar: calendar)

        #expect(schedule.unlockDate(forBookAt: 0) == joined)
        #expect(schedule.unlockDate(forBookAt: 2) == calendar.date(byAdding: .day, value: 14, to: joined)!)
    }
}