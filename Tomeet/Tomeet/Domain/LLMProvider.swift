import Foundation

enum LLMProviderKind: String, Codable, Sendable {
    /// 内置：走自家 BFF，key 只在服务器上。
    case builtIn
    /// 用户自带：OpenAI 兼容的 chat-completions 端点，key 存 Keychain。
    case openAICompatible

    var displayName: String {
        switch self {
        case .builtIn:          return String(localized: "Tomeet AI")
        case .openAICompatible: return String(localized: "Your provider")
        }
    }
}

/// 配置里**没有 key**。key 只在 Keychain，account 是它在那里的名字。
struct LLMProviderConfig: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var kind: LLMProviderKind
    var baseURL: String
    var model: String
    var keychainAccount: String

    static let builtIn = LLMProviderConfig(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Tomeet AI",
        kind: .builtIn,
        baseURL: "",
        model: "",
        keychainAccount: ""
    )

    var isBuiltIn: Bool { kind == .builtIn }

    var isUsable: Bool {
        isBuiltIn || (!baseURL.isEmpty && !model.isEmpty)
    }
}