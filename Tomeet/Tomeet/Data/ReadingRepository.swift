import Foundation
import SwiftData

/// 阅读记录 / 反思的读写。所有查询集中在这里，视图不直接写 FetchDescriptor。
@MainActor
final class ReadingRepository: ReadingHistoryProviding {
    private let context: ModelContext
    private let calendar: Calendar

    init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
    }

    func statistics(now: Date) throws -> ReadingStatistics {
        let records = try context.fetch(FetchDescriptor<ReadingRecord>())
        var daily: [Date: Int] = [:]
        for record in records {
            daily[calendar.startOfDay(for: record.date), default: 0] += record.seconds
        }
        let today = daily[calendar.startOfDay(for: now)] ?? 0
        let books = try context.fetch(FetchDescriptor<Book>())
        let finished = books.filter { $0.readingProgress >= 0.99 }.count
        let started = Set(records.map(\.bookID)).count
        return ReadingStatistics(
            totalSeconds: daily.values.reduce(0, +),
            todaySeconds: today,
            streakDays: ReadingMetrics.streak(endingAt: now, calendar: calendar, daily: daily),
            booksStarted: max(started, books.filter { $0.readingProgress > 0 }.count),
            booksFinished: finished,
            booksInLibrary: books.count,
            dailySeconds: daily
        )
    }

    func bookTotals() throws -> [BookReadingTotal] {
        let records = try context.fetch(FetchDescriptor<ReadingRecord>())
        let books = try context.fetch(FetchDescriptor<Book>())
        var totals: [UUID: Int] = [:]
        var titles: [UUID: String] = [:]
        for record in records {
            totals[record.bookID, default: 0] += record.seconds
            titles[record.bookID] = record.bookTitle
        }
        return totals.map { bookID, seconds in
            let book = books.first { $0.id == bookID }
            return BookReadingTotal(
                id: bookID,
                title: book?.title ?? titles[bookID] ?? "Untitled",
                author: book?.author ?? "",
                seconds: seconds
            )
        }
        .sorted { $0.seconds > $1.seconds }
    }

    func reflections(limit: Int?) throws -> [ReflectionEntry] {
        var descriptor = FetchDescriptor<Reflection>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        if let limit { descriptor.fetchLimit = limit }
        return try context.fetch(descriptor).map {
            ReflectionEntry(
                id: $0.id,
                date: $0.date,
                bookID: $0.bookID,
                bookTitle: $0.bookTitle,
                rating: $0.rating,
                note: $0.note
            )
        }
    }

    func saveReflection(_ draft: ReflectionDraft) throws {
        let trimmed = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft.rating != nil || !trimmed.isEmpty else { return }
        context.insert(Reflection(
            date: draft.date,
            bookID: draft.bookID,
            bookTitle: draft.bookTitle,
            rating: draft.rating,
            note: trimmed
        ))
        try context.save()
    }
}