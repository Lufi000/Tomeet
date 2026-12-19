import Foundation
import Testing
@testable import Tomeet

@Suite("Reading stats")
struct ReadingStatsTests {
    @Test func streakCountsBackFromToday() {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        var daily: [Date: Int] = [:]
        for offset in 0..<3 {
            daily[calendar.date(byAdding: .day, value: -offset, to: today)!] = 60
        }
        #expect(ReadingStats.streak(endingAt: today, calendar: calendar, daily: daily) == 3)
    }

    @Test func streakSurvivesEmptyToday() {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let before = calendar.date(byAdding: .day, value: -2, to: today)!
        #expect(ReadingStats.streak(endingAt: today, calendar: calendar,
                                    daily: [yesterday: 60, before: 60]) == 2)
    }

    @Test func durationTextNeverSaysZeroMinutesForSomethingRead() {
        #expect(ReadingStats.durationText(seconds: 10) == "1 min")
        #expect(ReadingStats.durationText(seconds: 3_600) == "1 h")
        #expect(ReadingStats.durationText(seconds: 3_900) == "1 h 5 min")
    }

    @Test func secondsInRangeUsesHalfOpenInterval() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let end = start.addingTimeInterval(86_400)
        let stats = ReadingStatistics(dailySeconds: [
            start: 60,
            start.addingTimeInterval(3_600): 120,
            end: 900
        ])
        #expect(stats.seconds(from: start, to: end) == 180)
    }
}

@Suite("Discovery")
struct DiscoveryTests {
    private let candidates = [
        DiscoverableBook(id: UUID(), title: "Self Book", author: "A", themes: ["know-yourself"],
                         summary: nil, isPublicDomain: true, estimatedMinutes: 180),
        DiscoverableBook(id: UUID(), title: "Long Book", author: "B", themes: ["history"],
                         summary: nil, isPublicDomain: true, estimatedMinutes: 900),
        DiscoverableBook(id: UUID(), title: "Upload", author: "C", themes: ["love"],
                         summary: nil, isPublicDomain: false, estimatedMinutes: 120),
    ]

    @Test func filtersAndReasonsComeFromRealMatches() {
        var preference = DiscoveryPreference()
        preference.themes = ["know-yourself"]
        let results = RecommendationEngine.recommend(candidates: candidates, preference: preference, history: [])
        #expect(results.count == 1)
        #expect(results.first?.reason.contains("Same theme") == true)
    }

    @Test func startedBooksAreExcluded() {
        let history = [DiscoveryHistoryItem(bookID: candidates[0].id, title: "Self Book", themes: ["know-yourself"])]
        let results = RecommendationEngine.recommend(candidates: candidates, preference: .all, history: history)
        #expect(!results.contains { $0.bookID == candidates[0].id })
    }

    @Test func uploadsCanBeTurnedOff() {
        var preference = DiscoveryPreference()
        preference.includeUploads = false
        let results = RecommendationEngine.recommend(candidates: candidates, preference: preference, history: [])
        #expect(!results.contains { $0.bookID == candidates[2].id })
    }
}

@Suite("Shelf filter")
struct ShelfFilterTests {
    @Test func catalogBooksArePublicDomain() {
        #expect(ShelfFilter.shelf(catalogID: "x", sourceFileName: "x") == .publicDomain)
        #expect(ShelfFilter.shelf(catalogID: nil, sourceFileName: "x") == .uploads)
        #expect(ShelfFilter.shelf(catalogID: nil, sourceFileName: nil) == .all)
        #expect(ShelfFilter.uploads.admits(catalogID: nil, sourceFileName: "x"))
        #expect(!ShelfFilter.uploads.admits(catalogID: "x", sourceFileName: "x"))
    }
}

@Suite("Prompt assembly")
struct PromptAssemblyTests {
    @Test func excerptCentersAroundOffsetAndStopsAtSentence() {
        let text = String(repeating: "a", count: 500) + "。tail"
        let excerpt = PromptAssembly.excerpt(from: text, aroundCharacterOffset: 500, limit: 100)
        #expect(excerpt.hasSuffix("。"))
        #expect(excerpt.count <= 100)
    }

    @Test func promptStatesBookAndThemes() {
        let prompt = PromptAssembly.systemPrompt(
            bookTitle: "Book", author: "Author", summary: "Summary",
            themes: ["know-yourself"], excerpt: "Text"
        )
        #expect(prompt.contains("Book"))
        #expect(prompt.contains("Author"))
        #expect(prompt.contains("know-yourself"))
        #expect(prompt.contains("Excerpt"))
    }

    @Test func locationOffsetParses() {
        #expect(PromptAssembly.characterOffset(from: "3:120") == 120)
        #expect(PromptAssembly.characterOffset(from: nil) == nil)
    }
}