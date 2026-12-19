import Foundation
import SwiftData
import Testing
@testable import Tomeet

/// 仓库层只做「取数 → 领域值」的翻译，所以测试也按这个边界写：
/// 往内存库里放几行，断言视图会拿到的那个值。
@Suite("Reading repository")
@MainActor
struct ReadingRepositoryTests {
    /// 必须由测试自己持有 container：它一旦释放，mainContext 会失效。
    private func makeContainer() throws -> ModelContainer {
        try ModelContainerFactory.make(isStoredInMemoryOnly: true)
    }

    @Test func statisticsSumRecordsAndCountStarts() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_700_100_000)
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!

        let a = UUID(), b = UUID()
        context.insert(ReadingRecord(date: today.addingTimeInterval(60), seconds: 300, bookID: a, bookTitle: "A"))
        context.insert(ReadingRecord(date: today.addingTimeInterval(120), seconds: 120, bookID: b, bookTitle: "B"))
        context.insert(ReadingRecord(date: yesterday.addingTimeInterval(60), seconds: 600, bookID: a, bookTitle: "A"))
        try context.save()

        let repo = ReadingRepository(context: context, calendar: calendar)
        let stats = try repo.statistics(now: now)

        #expect(stats.todaySeconds == 420)
        #expect(stats.totalSeconds == 1_020)
        #expect(stats.booksStarted == 2)
        #expect(stats.streakDays == 2)
    }

    @Test func bookTotalsSumPerBookAndSortDescending() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let a = UUID(), b = UUID()
        context.insert(ReadingRecord(date: .now, seconds: 60, bookID: a, bookTitle: "Alpha"))
        context.insert(ReadingRecord(date: .now, seconds: 90, bookID: a, bookTitle: "Alpha"))
        context.insert(ReadingRecord(date: .now, seconds: 400, bookID: b, bookTitle: "Beta"))
        try context.save()

        let totals = try ReadingRepository(context: context).bookTotals()

        #expect(totals.map(\.title) == ["Beta", "Alpha"])
        #expect(totals.first?.seconds == 400)
        #expect(totals.last?.seconds == 150)
    }

    @Test func reflectionWithoutRatingOrNoteIsNotSaved() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let repo = ReadingRepository(context: context)

        try repo.saveReflection(ReflectionDraft(
            bookID: UUID(), bookTitle: "A", rating: nil, note: "   ", date: .now
        ))
        #expect(try repo.reflections(limit: nil).isEmpty)

        try repo.saveReflection(ReflectionDraft(
            bookID: UUID(), bookTitle: "A", rating: 4, note: "  good  ", date: .now
        ))
        let saved = try repo.reflections(limit: nil)
        #expect(saved.count == 1)
        #expect(saved.first?.note == "good")
        #expect(saved.first?.rating == 4)
    }
}

@Suite("Growth repository")
@MainActor
struct GrowthRepositoryTests {
    @Test func unlockIsRecordedOnceAndDrainedOnce() throws {
        let container = try ModelContainerFactory.make(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let now = Date(timeIntervalSince1970: 1_700_200_000)
        // 60 分钟 → 解锁 snail（0 分钟是默认档，不写行）。
        context.insert(ReadingRecord(date: now, seconds: 3_600, bookID: UUID(), bookTitle: "A"))
        try context.save()
        let repo = GrowthRepository(context: context)

        let first = try repo.evaluate(now: now)
        _ = try repo.evaluate(now: now)
        let unlocks = try context.fetch(FetchDescriptor<AchievementUnlock>())

        #expect(first.totalMinutes == 60)
        #expect(unlocks.filter { $0.achievementID == "animal:snail" }.count == 1)
        #expect(try repo.drainNewlyUnlockedAnimals(now: now).contains(.snail))
        #expect(try repo.drainNewlyUnlockedAnimals(now: now).isEmpty)
    }
}

@Suite("Provider repository")
@MainActor
struct ProviderRepositoryTests {
    @Test func providerRoundTripsWithoutAnySecret() throws {
        let container = try ModelContainerFactory.make(isStoredInMemoryOnly: true)
        let repo = ProviderRepository(context: container.mainContext)
        let config = LLMProviderConfig(
            id: UUID(),
            name: "Local",
            kind: .openAICompatible,
            baseURL: "https://example.com/v1",
            model: "m",
            keychainAccount: "provider-test"
        )

        try repo.saveProvider(config)
        let loaded = try #require(try repo.providers().first)
        #expect(loaded.name == "Local")
        #expect(loaded.baseURL == "https://example.com/v1")
        #expect(loaded.keychainAccount == "provider-test")

        try repo.deleteProvider(id: config.id)
        #expect(try repo.providers().isEmpty)
    }

    @Test func discoveryPreferenceRoundTrips() throws {
        let container = try ModelContainerFactory.make(isStoredInMemoryOnly: true)
        let repo = DiscoveryPreferenceRepository(context: container.mainContext)
        #expect(try repo.load() == .all)

        let preference = DiscoveryPreference(
            themes: ["know-yourself"],
            includePublicDomain: true,
            includeUploads: false,
            maxMinutes: 240
        )
        try repo.save(preference)
        #expect(try repo.load() == preference)
    }
}

@Suite("Provider endpoint")
struct ProviderEndpointTests {
    @Test func endpointAppendsChatCompletionsOnce() {
        #expect(OpenAICompatibleChatService.endpoint(from: "https://api.example.com/v1")?.absoluteString
            == "https://api.example.com/v1/chat/completions")
        #expect(OpenAICompatibleChatService.endpoint(from: "https://api.example.com/v1/")?.absoluteString
            == "https://api.example.com/v1/chat/completions")
        #expect(OpenAICompatibleChatService.endpoint(from: "https://api.example.com/v1/chat/completions")?.absoluteString
            == "https://api.example.com/v1/chat/completions")
        #expect(OpenAICompatibleChatService.endpoint(from: "   ") == nil)
    }
}