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

/// 内置的 OpenAI 兼容预设：选一个、填 key 就能用，端点和默认模型都替用户填好。
struct ProviderPreset: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let baseURL: String
    let defaultModel: String

    /// 品牌名不翻译；"Custom" 走本地化。
    var displayName: String {
        id == Self.customID ? String(localized: "Custom") : name
    }

    static let customID = "custom"

    static let all: [ProviderPreset] = [
        ProviderPreset(id: "openai",      name: "OpenAI",      baseURL: "https://api.openai.com/v1",                     defaultModel: "gpt-4o-mini"),
        ProviderPreset(id: "deepseek",    name: "DeepSeek",    baseURL: "https://api.deepseek.com",                      defaultModel: "deepseek-chat"),
        ProviderPreset(id: "moonshot",    name: "Moonshot Kimi", baseURL: "https://api.moonshot.cn/v1",                  defaultModel: "moonshot-v1-8k"),
        ProviderPreset(id: "zhipu",       name: "智谱 GLM",    baseURL: "https://open.bigmodel.cn/api/paas/v4",          defaultModel: "glm-4-flash"),
        ProviderPreset(id: "qwen",        name: "通义千问",    baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", defaultModel: "qwen-plus"),
        ProviderPreset(id: "openrouter",  name: "OpenRouter",  baseURL: "https://openrouter.ai/api/v1",                  defaultModel: "openrouter/auto"),
        ProviderPreset(id: "siliconflow", name: "硅基流动",    baseURL: "https://api.siliconflow.cn/v1",                 defaultModel: "deepseek-ai/DeepSeek-V3"),
        ProviderPreset(id: "ollama",      name: "Ollama (local)", baseURL: "http://localhost:11434/v1",                  defaultModel: "llama3.1"),
        ProviderPreset(id: customID,      name: "Custom",      baseURL: "",                                              defaultModel: ""),
    ]

    static func named(_ id: String) -> ProviderPreset? {
        all.first { $0.id == id }
    }

    /// 已存配置按 baseURL 反查预设；对不上就归为 Custom，保留原值。
    static func matching(baseURL: String) -> ProviderPreset {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return all.first {
            $0.id != customID
                && $0.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == normalized
        } ?? named(customID)!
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