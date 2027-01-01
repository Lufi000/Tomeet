import Foundation

/// 发现页 AI 推荐：固定走内置 BFF（发现新书是系统能力，提示词与输出 schema 都按内置模型调校，
/// 不该被用户自带的 OpenAI-compatible provider 绑架），流式收齐模型回复后结构化解析。
enum DiscoveryRecommendationService {
    /// 6 本书 + 阶段 + 理由比普通对话长，发现页单独给足输出预算。
    static let maxTokens = 2048

    static func makeChatService() -> DeepSeekChatService {
        var chat = DeepSeekChatService()
        chat.maxTokens = maxTokens
        return chat
    }

    static func generate(preference: DiscoveryPreference,
                         history: [DiscoveryHistoryItem],
                         themeNames: [String: String],
                         language: String,
                         limit: Int,
                         refinement: DiscoveryRefinement? = nil) async throws -> [AIRecommendation] {
        try await generate(
            using: makeChatService(),
            preference: preference,
            history: history,
            themeNames: themeNames,
            language: language,
            limit: limit,
            refinement: refinement
        )
    }

    static func generate(using chat: any ChatService,
                         preference: DiscoveryPreference,
                         history: [DiscoveryHistoryItem],
                         themeNames: [String: String],
                         language: String,
                         limit: Int,
                         refinement: DiscoveryRefinement? = nil) async throws -> [AIRecommendation] {
        let prompt = DiscoveryPrompt.userMessage(
            preference: preference,
            history: history,
            themeNames: themeNames,
            language: language,
            limit: limit,
            refinement: refinement
        )
#if DEBUG
        if refinement != nil {
            NSLog("%@", "[Discover] refinement prompt: \(prompt.replacingOccurrences(of: "\n", with: " | "))")
        }
#endif
        let message = ChatMessage(role: .user, text: prompt)
        var reply = ""
        do {
            for try await chunk in chat.replyStream(to: [message], contextBook: nil) {
                if Task.isCancelled { throw CancellationError() }
                reply += chunk
            }
        } catch {
#if DEBUG
            NSLog("%@", "[Discover] stream failed after \(reply.count) chars: \(error)")
#endif
            throw error
        }
        let items = AIRecommendationParser.parse(reply, limit: limit)
        guard !items.isEmpty else {
#if DEBUG
            NSLog("%@", "[Discover] unparsable reply (\(reply.count) chars): \(String(reply.prefix(300)))")
#endif
            throw DiscoveryRecommendationError.unparsableResponse
        }
        return items
    }
}

/// 成功的 AI 推荐按请求指纹缓存到 UserDefaults，避免每次进发现页都打模型。
struct DiscoveryRecommendationCache {
    static let storageKey = "discovery.ai.recommendations.cache.v1"
    static let maxEntries = 5
    static let ttl: TimeInterval = 24 * 60 * 60

    private struct Entry: Codable {
        let key: String
        let items: [AIRecommendation]
        let savedAt: Date
    }

    private let defaults: UserDefaults
    private let now: () -> Date

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    func load(key: String) -> [AIRecommendation]? {
        guard let entry = readEntries().first(where: { $0.key == key }),
              now().timeIntervalSince(entry.savedAt) < Self.ttl,
              !entry.items.isEmpty
        else { return nil }
        return entry.items
    }

    func save(_ items: [AIRecommendation], key: String) {
        guard !items.isEmpty else { return }
        var entries = readEntries().filter { $0.key != key }
        entries.insert(Entry(key: key, items: items, savedAt: now()), at: 0)
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private func readEntries() -> [Entry] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return [] }
        return entries
    }
}

/// 发现页「加入待读」清单的持久化存储。
///
/// 只保存 AI 返回的书名 / 作者 / 阶段 / 理由，不关联本地 `Book`（推荐来自模型，
/// 本地书架可能根本没有这本书），因此用 UserDefaults JSON 轻量存储，不新增 SwiftData 模型。
struct DiscoveryReadingListStore {
    static let storageKey = "discovery.ai.readingList.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [AIRecommendation] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let items = try? JSONDecoder().decode([AIRecommendation].self, from: data)
        else { return [] }
        return Self.unique(items)
    }

    func save(_ items: [AIRecommendation]) {
        guard let data = try? JSONEncoder().encode(Self.unique(items)) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    /// `AIRecommendation.id` 由归一化的书名 + 作者生成，用于去重并保持原有顺序。
    private static func unique(_ items: [AIRecommendation]) -> [AIRecommendation] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}
