import Foundation
import SwiftData

/// 当前选中的 provider。只存 id（非机密）；key 在 Keychain。
enum ProviderSelection {
    static let defaultsKey = "llm.selectedProviderID"

    static func selectedID() -> UUID? {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey) else { return nil }
        return UUID(uuidString: raw)
    }

    static func setSelected(_ id: UUID?) {
        if let id {
            UserDefaults.standard.set(id.uuidString, forKey: defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }
}

/// 把「用户配置」变成 `ChatService`。没配置好就回落到内置 BFF，
/// 让聊天永远不会因为设置缺失而完全不可用。
@MainActor
enum ProviderChatService {
    static func resolve(context: ModelContext, book: Book?) -> any ChatService {
        let repository = ProviderRepository(context: context)
        guard let selectedID = ProviderSelection.selectedID(),
              let config = (try? repository.providers())?.first(where: { $0.id == selectedID }),
              !config.isBuiltIn,
              let key = try? KeychainStore().secret(account: config.keychainAccount),
              !key.isEmpty
        else {
            return DeepSeekChatService()
        }

        let prompt = PromptAssembly.systemPrompt(
            bookTitle: book?.title,
            author: book?.author,
            summary: book?.summary,
            themes: book?.themes ?? [],
            excerpt: book.flatMap { excerpt(for: $0) }
        )
        return OpenAICompatibleChatService(
            baseURL: config.baseURL,
            model: config.model,
            apiKey: key,
            systemPrompt: prompt
        )
    }

    /// 当前阅读位置附近的正文，作为给模型的上下文。解析失败就只给元数据。
    static func excerpt(for book: Book) -> String? {
        guard let directory = BookSourceResolver.existingDirectoryURL(for: book),
              let document = try? EPUBParser.parseBook(at: directory),
              !document.chapters.isEmpty
        else { return nil }

        let location = book.currentLocation.flatMap(ReaderLocation.init(encoded:))
        let index = min(max(location?.chapterIndex ?? 0, 0), document.chapters.count - 1)
        let excerpt = PromptAssembly.excerpt(
            from: document.chapters[index].plainText,
            aroundCharacterOffset: location?.charOffset
        )
        return excerpt.isEmpty ? nil : excerpt
    }
}