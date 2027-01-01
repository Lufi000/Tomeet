import Foundation

enum ChatServiceError: LocalizedError {
    case http(statusCode: Int)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .http(let code): return String(localized: "AI service returned HTTP \(code).")
        case .emptyResponse: return String(localized: "AI service returned an empty response.")
        }
    }
}

/// 经自家 BFF 代理访问 DeepSeek（OpenAI 兼容格式）的流式实现。
/// 流式解析思路复用自 CycleAdvisor 的 LLMService（URLSession.bytes + 逐行 SSE）。
struct DeepSeekChatService: ChatService {
    var model = "deepseek-chat"
    var maxTokens = 1024
    var temperature = 0.7
    var baseURL = URL(string: "https://tomeet-api.smallbeebee.com/v1/chat/completions")!
    var deviceID: String

    private let appToken: String
    private let session: URLSession

    init(
        appToken: String = Secrets.bffAppToken,
        deviceID: String = DeviceIDProvider().id,
        session: URLSession = .shared
    ) {
        self.appToken = appToken
        self.deviceID = deviceID
        self.session = session
    }

    // MARK: - ChatService

    func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try buildURLRequest(messages: messages, contextBook: contextBook)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw ChatServiceError.http(statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1)
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard let data = Self.sseData(from: line),
                              let content = try Self.deltaContent(from: data),
                              !content.isEmpty
                        else { continue }
                        continuation.yield(content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            // 消费方取消（防抖换 query / 离开页面）时一并取消请求，
            // 避免已取消的请求仍在服务端扣减每日配额。
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 与 `replyStream` 走同一套请求与 SSE 解析，但额外透出 `reasoning_content`。
    func replyEvents(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try buildURLRequest(messages: messages, contextBook: contextBook)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                        throw ChatServiceError.http(statusCode: (response as? HTTPURLResponse)?.statusCode ?? -1)
                    }
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard let data = Self.sseData(from: line),
                              let payload = try Self.ssePayload(from: data)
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

    // MARK: - Request

    func buildURLRequest(messages: [ChatMessage], contextBook: Book?) throws -> URLRequest {
        var apiMessages: [[String: String]] = [
            ["role": "system", "content": Self.systemPrompt(for: contextBook)]
        ]
        apiMessages += messages.map {
            ["role": $0.role == .user ? "user" : "assistant", "content": $0.text]
        }

        let body: [String: Any] = [
            "model": model,
            "messages": apiMessages,
            "stream": true,
            "temperature": temperature,
            "max_tokens": maxTokens
        ]

        var request = URLRequest(url: baseURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(appToken, forHTTPHeaderField: "X-App-Token")
        request.setValue(deviceID, forHTTPHeaderField: "X-Device-ID")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func systemPrompt(for book: Book?) -> String {
        let base = "You are Tomeet, an AI reading companion. Reply in the same language the user writes in. Keep answers focused and conversational."
        guard let book else {
            return base + " Help the user with reading, books, and ideas."
        }
        return base + " The user is currently reading \"\(book.title)\" by \(book.author). Answer with this book in mind: unpack its ideas, dig into concepts the user asks about, and connect them to the reader's own situation."
    }

    // MARK: - SSE parsing

    /// 兼容 `data: xxx` 与 `data:xxx` 两种 SSE 行格式，忽略 [DONE]、空行和注释行。
    nonisolated static func sseData(from line: String) -> Data? {
        var payload = line
        if payload.hasPrefix("data: ") {
            payload.removeFirst(6)
        } else if payload.hasPrefix("data:") {
            payload.removeFirst(5)
        } else {
            return nil
        }
        guard payload != "[DONE]" else { return nil }
        return payload.data(using: .utf8)
    }

    /// 单个 SSE chunk 中 delta 的正文与推理内容。
    struct DeltaPayload: Equatable, Sendable {
        let reasoning: String?
        let content: String?
    }

    /// 从单个 SSE chunk 的 JSON 中提取 delta；没有 delta 返回 nil。
    nonisolated static func ssePayload(from data: Data) throws -> DeltaPayload? {
        struct Chunk: Decodable {
            struct Choice: Decodable {
                struct Delta: Decodable {
                    let content: String?
                    let reasoningContent: String?

                    enum CodingKeys: String, CodingKey {
                        case content
                        case reasoningContent = "reasoning_content"
                    }
                }
                let delta: Delta?
            }
            let choices: [Choice]
        }
        guard let delta = try JSONDecoder().decode(Chunk.self, from: data).choices.first?.delta else {
            return nil
        }
        return DeltaPayload(reasoning: delta.reasoningContent, content: delta.content)
    }

    /// 从单个 SSE chunk 的 JSON 中提取 delta.content；无内容返回 nil。
    nonisolated static func deltaContent(from data: Data) throws -> String? {
        try ssePayload(from: data)?.content
    }
}
