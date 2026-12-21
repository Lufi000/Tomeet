import Foundation
import Testing
@testable import Tomeet

@Suite("AI discovery recommendations")
struct DiscoveryAITests {
    // MARK: - Parser

    @Test func parserReadsPlainJSONArray() {
        let raw = #"[{"title":"Book A","author":"Author A","reason":"Because you like history."},{"title":"Book B","author":"Author B","reason":"Short and sharp."}]"#
        let items = AIRecommendationParser.parse(raw)
        #expect(items.count == 2)
        #expect(items[0].title == "Book A")
        #expect(items[0].author == "Author A")
        #expect(items[0].reason == "Because you like history.")
    }

    @Test func parserToleratesCodeFencesAndSurroundingText() {
        let raw = """
        Here you go:
        ```json
        [{"title":"Book A","author":"Author A","reason":"Reason."}]
        ```
        """
        let items = AIRecommendationParser.parse(raw)
        #expect(items.map(\.title) == ["Book A"])
    }

    @Test func parserDropsInvalidEntriesDedupesAndHonorsLimit() {
        let raw = #"""
        [
          {"title":"  ","author":"A","reason":"R"},
          {"title":"Book A","author":"Author A","reason":"Reason 1"},
          {"title":"book a","author":"author a","reason":"Duplicate"},
          {"title":"Book B","author":"","reason":"R"},
          {"title":"Book C","author":"Author C","reason":"Reason 2"},
          {"title":"Book D","author":"Author D","reason":"Reason 3"}
        ]
        """#
        let items = AIRecommendationParser.parse(raw, limit: 2)
        #expect(items.map(\.title) == ["Book A", "Book C"])
    }

    @Test func parserReturnsEmptyForGarbageSoCallerFallsBack() {
        #expect(AIRecommendationParser.parse("not json at all").isEmpty)
        #expect(AIRecommendationParser.parse(#"{"title":"only object"}"#).isEmpty)
        #expect(AIRecommendationParser.parse(#"[{"title":"missing fields"}]"#).isEmpty)
        #expect(AIRecommendationParser.parse("").isEmpty)
    }

    // MARK: - Prompt & cache key

    @Test func promptCarriesPreferencesHistoryAndLanguage() {
        var preference = DiscoveryPreference()
        preference.themes = ["history"]
        preference.query = "Rome"
        preference.maxMinutes = 300
        let history = [DiscoveryHistoryItem(bookID: UUID(), title: "Meditations", themes: ["philosophy"])]

        let prompt = DiscoveryPrompt.userMessage(
            preference: preference,
            history: history,
            themeNames: ["history": "History", "philosophy": "Philosophy"],
            language: "Simplified Chinese (zh-Hans)",
            limit: 4
        )

        #expect(prompt.contains("Recommend 4 books"))
        #expect(prompt.contains("History"))
        #expect(prompt.contains("Rome"))
        #expect(prompt.contains("300"))
        #expect(prompt.contains("Meditations"))
        #expect(prompt.contains("Philosophy"))
        #expect(prompt.contains("Simplified Chinese (zh-Hans)"))
        #expect(prompt.contains("\"title\""))
        #expect(prompt.contains("\"author\""))
        #expect(prompt.contains("\"reason\""))
    }

    @Test func cacheKeyChangesWithPreferenceHistoryAndLanguage() {
        let id = UUID()
        let history = [DiscoveryHistoryItem(bookID: id, title: "Meditations", themes: ["philosophy"])]
        let base = DiscoveryPrompt.cacheKey(preference: .all, history: history, language: "English (en)", limit: 6)

        var themed = DiscoveryPreference.all
        themed.themes = ["history"]
        let themedKey = DiscoveryPrompt.cacheKey(preference: themed, history: history, language: "English (en)", limit: 6)

        let otherHistory = [DiscoveryHistoryItem(bookID: id, title: "Meditations", themes: ["philosophy"]),
                            DiscoveryHistoryItem(bookID: UUID(), title: "Republic", themes: ["politics"])]
        let historyKey = DiscoveryPrompt.cacheKey(preference: .all, history: otherHistory, language: "English (en)", limit: 6)
        let languageKey = DiscoveryPrompt.cacheKey(preference: .all, history: history, language: "Japanese (ja)", limit: 6)

        #expect(base != themedKey)
        #expect(base != historyKey)
        #expect(base != languageKey)
    }

    // MARK: - Shelf matching

    @Test func matcherFindsShelfBookIgnoringCase() {
        let id = UUID()
        let recommendation = AIRecommendation(title: "meditations", author: "marcus aurelius", reason: "r")
        let match = DiscoveryMatcher.shelfMatch(
            for: recommendation,
            among: [(id: id, title: "Meditations", author: "Marcus Aurelius")]
        )
        #expect(match == id)
    }

    @Test func matcherRefusesAmbiguousTitleWhenAuthorDiffers() {
        let first = UUID()
        let second = UUID()
        let recommendation = AIRecommendation(title: "Letters", author: "Someone Else", reason: "r")
        let match = DiscoveryMatcher.shelfMatch(
            for: recommendation,
            among: [(id: first, title: "Letters", author: "Author One"),
                    (id: second, title: "Letters", author: "Author Two")]
        )
        #expect(match == nil)
    }

    // MARK: - Cache

    @Test func cacheRoundTripsIsolatesKeysAndExpires() {
        let suiteName = "discovery-ai-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        var now = Date(timeIntervalSince1970: 1_700_000_000)
        let cache = DiscoveryRecommendationCache(defaults: defaults, now: { now })
        let items = [AIRecommendation(title: "Book", author: "Author", reason: "Reason")]

        cache.save(items, key: "k1")
        #expect(cache.load(key: "k1") == items)
        #expect(cache.load(key: "k2") == nil)

        now = now.addingTimeInterval(DiscoveryRecommendationCache.ttl + 1)
        #expect(cache.load(key: "k1") == nil)
    }

    // MARK: - Service

    private struct StreamingChatService: ChatService {
        let chunks: [String]
        let shouldFail: Bool

        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                for chunk in chunks {
                    continuation.yield(chunk)
                }
                if shouldFail {
                    continuation.finish(throwing: ChatServiceError.emptyResponse)
                } else {
                    continuation.finish()
                }
            }
        }
    }

    @Test func serviceCollectsStreamedChunksAndParses() async throws {
        let chat = StreamingChatService(
            chunks: [#"[{"title":"A","#, #""author":"B","reason":"C"}]"#],
            shouldFail: false
        )
        let items = try await DiscoveryRecommendationService.generate(
            using: chat,
            preference: .all,
            history: [],
            themeNames: [:],
            language: "English (en)",
            limit: 6
        )
        #expect(items.map(\.title) == ["A"])
    }

    @Test func serviceThrowsWhenModelOutputIsUnparsable() async {
        let chat = StreamingChatService(chunks: ["sorry, no json here"], shouldFail: false)
        do {
            _ = try await DiscoveryRecommendationService.generate(
                using: chat,
                preference: .all,
                history: [],
                themeNames: [:],
                language: "English (en)",
                limit: 6
            )
            Issue.record("Expected unparsable response error")
        } catch is DiscoveryRecommendationError {
            // expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
