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
    private func makeBook(title: String, pages: Int?, progress: Double, finishedAt: Date?) -> Book {
        Book(
            title: title,
            author: "Author",
            format: .epub,
            addedDate: finishedAt ?? .now,
            lastOpenedDate: finishedAt,
            readingProgress: progress,
            pageCount: pages
        )
    }

    @Test func finishedBookUnlocksAntOnceAndDrainsOnce() throws {
        let container = try ModelContainerFactory.make(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let now = Date(timeIntervalSince1970: 1_700_200_000)
        context.insert(makeBook(title: "A", pages: 300, progress: 1, finishedAt: now))
        try context.save()
        let repo = GrowthRepository(context: context)

        let first = try repo.evaluate(now: now)
        _ = try repo.evaluate(now: now)
        let unlocks = try context.fetch(FetchDescriptor<AchievementUnlock>())

        #expect(abs(first.totals.heightCM - 1.95) < 0.0001)
        #expect(first.unlocked.map(\.animal.id) == ["ant"])
        #expect(unlocks.filter { $0.achievementID == "animal:ant" }.count == 1)
        #expect(try repo.drainNewlyUnlockedAnimals(now: now).map(\.id) == ["ant"])
        #expect(try repo.drainNewlyUnlockedAnimals(now: now).isEmpty)
    }

    @Test func adapterUsesLatestReflectionAndSortsRulerByFinishDate() throws {
        let container = try ModelContainerFactory.make(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let early = Date(timeIntervalSince1970: 1_700_100_000)
        let late = early.addingTimeInterval(86_400)
        let first = makeBook(title: "Early", pages: 200, progress: 1, finishedAt: early)
        let second = makeBook(title: "Late", pages: nil, progress: 1, finishedAt: late)
        let reading = makeBook(title: "Reading", pages: 400, progress: 0.5, finishedAt: nil)
        [first, second, reading].forEach(context.insert)
        context.insert(Reflection(date: early, bookID: first.id, bookTitle: first.title, rating: 3, note: ""))
        context.insert(Reflection(date: late, bookID: first.id, bookTitle: first.title, rating: 5, note: "好"))
        try context.save()

        let inputs = GrowthAdapter.inputs(
            books: try context.fetch(FetchDescriptor<Book>()),
            reflections: try context.fetch(FetchDescriptor<Reflection>())
        )
        let firstInput = try #require(inputs.first { $0.id == first.id })
        #expect(firstInput.rating == 5)
        #expect(firstInput.hasReflection)

        let spines = GrowthAdapter.rulerBooks(from: inputs)
        #expect(spines.map(\.title) == ["Early", "Late"])
        #expect(spines.last?.thicknessCM == ReadingMetrics.defaultThicknessCM)

        let snapshot = GrowthEngine.snapshot(for: inputs)
        #expect(snapshot.totals.finishedBooks == 2)
        #expect(GrowthAdapter.nextHeightGoalCM(for: inputs) == 10)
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

    @Test func requestTargetsUserEndpointModelAndOptionalKey() throws {
        let service = OpenAICompatibleChatService(
            baseURL: "https://api.example.com/v1/",
            model: "user-model",
            apiKey: "sk-user",
            systemPrompt: "system"
        )
        let withKey = try service.buildRequest(messages: [ChatMessage(role: .user, text: "hi")])
        #expect(withKey.url?.absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(withKey.value(forHTTPHeaderField: "Authorization") == "Bearer sk-user")
        let bodyData = try #require(withKey.httpBody)
        let body = try #require(
            JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
        )
        #expect(body["model"] as? String == "user-model")
        let apiMessages = try #require(body["messages"] as? [[String: String]])
        #expect(apiMessages.first?["content"] == "system")
        #expect(apiMessages.last?["content"] == "hi")

        let keyless = OpenAICompatibleChatService(
            baseURL: "https://api.example.com/v1",
            model: "user-model",
            apiKey: "",
            systemPrompt: "system"
        )
        let withoutKey = try keyless.buildRequest(messages: [])
        #expect(withoutKey.value(forHTTPHeaderField: "Authorization") == nil)
    }
}

@Suite("Provider chat service")
@MainActor
struct ProviderChatServiceTests {
    private final class FakeSecrets: SecretStoring {
        var values: [String: String] = [:]
        func setSecret(_ secret: String, account: String) throws { values[account] = secret }
        func secret(account: String) throws -> String? { values[account] }
        func deleteSecret(account: String) throws { values[account] = nil }
    }

    @Test func selectedProviderWithoutKeyStillUsesUserEndpoint() throws {
        let container = try ModelContainerFactory.make(isStoredInMemoryOnly: true)
        let config = LLMProviderConfig(
            id: UUID(),
            name: "Local",
            kind: .openAICompatible,
            baseURL: "http://localhost:11434/v1",
            model: "llama3",
            keychainAccount: "provider-keyless"
        )
        try ProviderRepository(context: container.mainContext).saveProvider(config)

        let previous = ProviderSelection.selectedID()
        ProviderSelection.setSelected(config.id)
        defer { ProviderSelection.setSelected(previous) }

        let service = ProviderChatService.resolve(
            context: container.mainContext,
            book: nil,
            secrets: FakeSecrets()
        )
        #expect(service is OpenAICompatibleChatService)
    }
}