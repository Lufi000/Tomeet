import Foundation

/// 用户自带 provider 的实现：OpenAI 兼容的 `/chat/completions`，SSE 流式。
/// key 可空（不需要鉴权的本地端点）；非空时只出现在请求头里，不写日志、不落盘。
struct OpenAICompatibleChatService: ChatService {
    let baseURL: String
    let model: String
    let apiKey: String
    let systemPrompt: String

    var maxTokens = 1024
    var temperature = 0.7
    private let session: URLSession

    init(baseURL: String,
         model: String,
         apiKey: String,
         systemPrompt: String,
         session: URLSession = .shared) {
        self.baseURL = baseURL
        self.model = model
        self.apiKey = apiKey
        self.systemPrompt = systemPrompt
        self.session = session
    }

    func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let request = try buildRequest(messages: messages)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw ChatServiceError.http(
                            statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1
                        )
                    }
                    for try await line in bytes.lines {
                        guard let data = DeepSeekChatService.sseData(from: line),
                              let content = try DeepSeekChatService.deltaContent(from: data),
                              !content.isEmpty
                        else { continue }
                        continuation.yield(content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// 自定义 provider 若是推理模型，`reasoning_content` 与正文分开返回。
    func replyEvents(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try buildRequest(messages: messages)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw ChatServiceError.http(
                            statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1
                        )
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard let data = DeepSeekChatService.sseData(from: line),
                              let payload = try DeepSeekChatService.ssePayload(from: data)
                        else { continue }
                        if let reasoning = payload.reasoning, !reasoning.isEmpty {
                            continuation.yield(.reasoning(reasoning))
                        }
                        if let content = payload.content, !content.isEmpty {
                            continuation.yield(.text(content))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func buildRequest(messages: [ChatMessage]) throws -> URLRequest {
        guard let endpoint = Self.endpoint(from: baseURL) else {
            throw URLError(.badURL)
        }

        var apiMessages: [[String: String]] = [
            ["role": "system", "content": systemPrompt]
        ]
        apiMessages += messages.map {
            ["role": $0.role == .user ? "user" : "assistant", "content": $0.text]
        }

        let body: [String: Any] = [
            "model": model,
            "messages": apiMessages,
            "stream": true,
            "temperature": temperature,
            "max_tokens": maxTokens,
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// 用户填 `https://api.openai.com/v1` 或完整端点都接受。
    static func endpoint(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let full = trimmed.hasSuffix("/chat/completions")
            ? trimmed
            : trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions"
        return URL(string: full)
    }
}