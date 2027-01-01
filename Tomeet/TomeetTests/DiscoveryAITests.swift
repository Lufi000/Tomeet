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

    @Test func parserReturnsEmptyForGarbageSoCallerShowsFailure() {
        #expect(AIRecommendationParser.parse("not json at all").isEmpty)
        #expect(AIRecommendationParser.parse(#"{"title":"only object"}"#).isEmpty)
        #expect(AIRecommendationParser.parse(#"[{"title":"missing fields"}]"#).isEmpty)
        #expect(AIRecommendationParser.parse("").isEmpty)
    }

    @Test func parserReadsStageAndTreatsMissingOrBlankStageAsNil() {
        let raw = #"""
        [
          {"title":"Book A","author":"Author A","stage":" 入门 ","reason":"Reason A"},
          {"title":"Book B","author":"Author B","stage":"  ","reason":"Reason B"},
          {"title":"Book C","author":"Author C","reason":"Reason C"}
        ]
        """#
        let items = AIRecommendationParser.parse(raw)
        #expect(items.map(\.stage) == ["入门", nil, nil])
    }

    // MARK: - Prompt & cache key

    @Test func promptCarriesQueryHistoryAndLanguage() {
        var preference = DiscoveryPreference()
        preference.query = "Rome"
        let history = [DiscoveryHistoryItem(bookID: UUID(), title: "Meditations", themes: ["philosophy"])]

        let prompt = DiscoveryPrompt.userMessage(
            preference: preference,
            history: history,
            themeNames: ["philosophy": "Philosophy"],
            language: "Simplified Chinese (zh-Hans)",
            limit: 4
        )

        #expect(prompt.contains("Recommend 4 books"))
        #expect(prompt.contains("Rome"))
        #expect(prompt.contains("Meditations"))
        #expect(prompt.contains("Philosophy"))
        #expect(prompt.contains("Simplified Chinese (zh-Hans)"))
        #expect(prompt.contains("\"title\""))
        #expect(prompt.contains("\"author\""))
        #expect(prompt.contains("\"reason\""))
        #expect(prompt.contains("\"stage\""))
    }

    @Test func cacheKeyChangesWithQueryHistoryAndLanguage() {
        let id = UUID()
        let history = [DiscoveryHistoryItem(bookID: id, title: "Meditations", themes: ["philosophy"])]
        let base = DiscoveryPrompt.cacheKey(preference: .all, history: history, language: "English (en)", limit: 6)

        var queried = DiscoveryPreference.all
        queried.query = "Rome"
        let queriedKey = DiscoveryPrompt.cacheKey(preference: queried, history: history, language: "English (en)", limit: 6)

        let otherHistory = [DiscoveryHistoryItem(bookID: id, title: "Meditations", themes: ["philosophy"]),
                            DiscoveryHistoryItem(bookID: UUID(), title: "Republic", themes: ["politics"])]
        let historyKey = DiscoveryPrompt.cacheKey(preference: .all, history: otherHistory, language: "English (en)", limit: 6)
        let languageKey = DiscoveryPrompt.cacheKey(preference: .all, history: history, language: "Japanese (ja)", limit: 6)

        #expect(base != queriedKey)
        #expect(base != historyKey)
        #expect(base != languageKey)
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

    @Test func defaultServiceUsesBuiltInBFFWithHeadroomForBookLists() {
        let chat = DiscoveryRecommendationService.makeChatService()
        #expect(chat.baseURL.absoluteString == "https://tomeet-api.smallbeebee.com/v1/chat/completions")
        #expect(chat.maxTokens == DiscoveryRecommendationService.maxTokens)
        #expect(chat.maxTokens >= 2048)
    }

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

    // MARK: - Refinement

    @Test func promptWithRefinementCarriesPreviousListInstructionAndSchema() {
        let previous = [
            AIRecommendation(title: "Meditations", author: "Marcus Aurelius", reason: "Start here.", stage: "入门"),
            AIRecommendation(title: "Atomic Habits", author: "James Clear", reason: "Apply it.", stage: "应用"),
        ]
        let prompt = DiscoveryPrompt.userMessage(
            preference: .all,
            history: [],
            themeNames: [:],
            language: "Simplified Chinese (zh-Hans)",
            limit: 6,
            refinement: DiscoveryRefinement(instruction: "换中文书", previous: previous)
        )

        #expect(prompt.contains("Revision request"))
        #expect(prompt.contains("Previous book list:"))
        #expect(prompt.contains("\"Meditations\""))
        #expect(prompt.contains("[stage: 入门]"))
        #expect(prompt.contains("换中文书"))
        #expect(prompt.contains("\"stage\""))
        #expect(prompt.contains("JSON array"))
        #expect(prompt.contains("Simplified Chinese (zh-Hans)"))
    }

    @Test func cacheKeyIncludesRefinementInstructionAndPreviousList() {
        let previousA = [AIRecommendation(title: "Book A", author: "Author A", reason: "R", stage: "入门")]
        let previousB = [AIRecommendation(title: "Book B", author: "Author B", reason: "R", stage: "入门")]
        let previousWithDifferentStage = [
            AIRecommendation(title: "Book A", author: "Author A", reason: "R", stage: "进阶")
        ]
        let base = DiscoveryPrompt.cacheKey(preference: .all, history: [], language: "English (en)", limit: 6)
        let refine = DiscoveryPrompt.cacheKey(
            preference: .all,
            history: [],
            language: "English (en)",
            limit: 6,
            refinement: DiscoveryRefinement(instruction: "Make it easier", previous: previousA)
        )
        let refineSameNormalized = DiscoveryPrompt.cacheKey(
            preference: .all,
            history: [],
            language: "English (en)",
            limit: 6,
            refinement: DiscoveryRefinement(instruction: "  make it easier ", previous: previousA)
        )
        let otherInstruction = DiscoveryPrompt.cacheKey(
            preference: .all,
            history: [],
            language: "English (en)",
            limit: 6,
            refinement: DiscoveryRefinement(instruction: "Use Chinese books", previous: previousA)
        )
        let otherPreviousList = DiscoveryPrompt.cacheKey(
            preference: .all,
            history: [],
            language: "English (en)",
            limit: 6,
            refinement: DiscoveryRefinement(instruction: "Make it easier", previous: previousB)
        )
        let otherPreviousStage = DiscoveryPrompt.cacheKey(
            preference: .all,
            history: [],
            language: "English (en)",
            limit: 6,
            refinement: DiscoveryRefinement(instruction: "Make it easier", previous: previousWithDifferentStage)
        )

        #expect(base != refine)
        #expect(refine == refineSameNormalized)
        #expect(refine != otherInstruction)
        #expect(refine != otherPreviousList)
        #expect(refine != otherPreviousStage)
    }

    @Test func servicePassesRefinementContextToModel() async throws {
        let chat = CapturingChatService(
            reply: #"[{"title":"A","author":"B","reason":"C","stage":"入门"}]"#
        )
        let previous = [AIRecommendation(title: "Old Book", author: "Old Author", reason: "R", stage: "进阶")]
        let items = try await DiscoveryRecommendationService.generate(
            using: chat,
            preference: .all,
            history: [],
            themeNames: [:],
            language: "English (en)",
            limit: 6,
            refinement: DiscoveryRefinement(instruction: "Make it easier", previous: previous)
        )
        #expect(items.map(\.title) == ["A"])
        let prompt = try #require(chat.messages.first?.text)
        #expect(prompt.contains("Old Book"))
        #expect(prompt.contains("Make it easier"))
        #expect(prompt.contains("Previous book list"))
    }

    private final class CapturingChatService: ChatService, @unchecked Sendable {
        private let lock = NSLock()
        private var captured: [ChatMessage] = []
        private let reply: String

        init(reply: String) {
            self.reply = reply
        }

        var messages: [ChatMessage] {
            lock.lock()
            defer { lock.unlock() }
            return captured
        }

        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            lock.lock()
            captured = messages
            lock.unlock()
            let reply = reply
            return AsyncThrowingStream { continuation in
                continuation.yield(reply)
                continuation.finish()
            }
        }
    }

    // MARK: - Reading list store

    @Test func readingListStorePersistsDedupesAndRemoves() {
        let suiteName = "discovery-reading-list-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DiscoveryReadingListStore(defaults: defaults)
        #expect(store.load().isEmpty)

        let first = AIRecommendation(title: "Book A", author: "Author A", reason: "Reason A", stage: "入门")
        let second = AIRecommendation(title: "Book B", author: "Author B", reason: "Reason B", stage: "进阶")

        store.save([first, second, first, AIRecommendation(title: " book a ", author: "AUTHOR A", reason: "dup")])
        let reopened = DiscoveryReadingListStore(defaults: defaults)
        #expect(reopened.load() == [first, second])

        reopened.save([second])
        #expect(reopened.load() == [second])

        reopened.save([])
        #expect(reopened.load().isEmpty)
    }
}
