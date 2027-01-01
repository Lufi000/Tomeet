import Foundation
import Testing
@testable import Tomeet

struct ReaderSentenceRangeTests {
    @Test func expandsEnglishWordToFullSentence() {
        let text = "The quick brown fox. It jumps over the lazy dog. Final."
        let selection = (text as NSString).range(of: "lazy")
        let range = ReaderSentenceRange.expanded(selection, in: text)
        #expect((text as NSString).substring(with: range) == "It jumps over the lazy dog.")
    }

    @Test func expandsChineseSentenceIncludingClosingQuote() {
        let text = "他走进房间。桌上放着一本书。“你要去哪儿？”她问。"
        let selection = (text as NSString).range(of: "去哪儿")
        let range = ReaderSentenceRange.expanded(selection, in: text)
        #expect((text as NSString).substring(with: range) == "“你要去哪儿？”")
    }

    @Test func skipsLineBreaksAndBlankLines() {
        let text = "第一句。\n\n第二句！\n\n第三句？"
        let selection = (text as NSString).range(of: "第二句")
        let range = ReaderSentenceRange.expanded(selection, in: text)
        #expect((text as NSString).substring(with: range) == "第二句！")
    }

    @Test func clampsToPageBoundaries() {
        let text = "brown fox jumps"
        let selection = (text as NSString).range(of: "fox")
        let range = ReaderSentenceRange.expanded(selection, in: text)
        #expect(range == NSRange(location: 0, length: (text as NSString).length))
    }

    @Test func doesNotStopAtDecimalPoint() {
        let text = "Pi is 3.14 today. Next sentence."
        let selection = (text as NSString).range(of: "today")
        let range = ReaderSentenceRange.expanded(selection, in: text)
        #expect((text as NSString).substring(with: range) == "Pi is 3.14 today.")
    }

    @Test func keepsOpeningQuoteOfNextSentence() {
        let text = "He left. \"Hello there.\" Next one."
        let selection = (text as NSString).range(of: "there")
        let range = ReaderSentenceRange.expanded(selection, in: text)
        #expect((text as NSString).substring(with: range) == "\"Hello there.\"")
    }

    @Test func expansionIsIdempotent() {
        let text = "Hello world. Next!"
        let selection = (text as NSString).range(of: "world")
        let once = ReaderSentenceRange.expanded(selection, in: text)
        let twice = ReaderSentenceRange.expanded(once, in: text)
        #expect(once == twice)
    }
}

@MainActor
struct AskAITests {
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [[ChatMessage]] = []
        private var _book: Book?

        func record(_ messages: [ChatMessage], book: Book?) {
            lock.lock()
            _requests.append(messages)
            _book = book
            lock.unlock()
        }

        var requests: [[ChatMessage]] {
            lock.lock()
            defer { lock.unlock() }
            return _requests
        }

        var messages: [ChatMessage] {
            requests.last ?? []
        }

        var contextBook: Book? {
            lock.lock()
            defer { lock.unlock() }
            return _book
        }
    }

    private struct StubChatService: ChatService {
        let reply: String
        let recorder: Recorder

        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            recorder.record(messages, book: contextBook)
            return AsyncThrowingStream { continuation in
                continuation.yield(reply)
                continuation.finish()
            }
        }
    }

    private struct FailingChatService: ChatService {
        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { $0.finish(throwing: URLError(.notConnectedToInternet)) }
        }
    }

    private final class FlakyChatService: ChatService, @unchecked Sendable {
        let reply: String
        let recorder: Recorder
        private let lock = NSLock()
        private var attempts = 0

        init(reply: String, recorder: Recorder) {
            self.reply = reply
            self.recorder = recorder
        }

        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            recorder.record(messages, book: contextBook)
            lock.lock()
            attempts += 1
            let attempt = attempts
            lock.unlock()
            return AsyncThrowingStream { continuation in
                if attempt == 1 {
                    continuation.finish(throwing: URLError(.notConnectedToInternet))
                } else {
                    continuation.yield(reply)
                    continuation.finish()
                }
            }
        }
    }

    @Test func sendStreamsAnswerWithSelectedSentenceInPromptAndBookContext() async throws {
        let book = Book(title: "沉思录", author: "Marcus Aurelius", format: .epub)
        let recorder = Recorder()
        let viewModel = AskAIViewModel(
            selectedText: "  serendipity happens.  ",
            book: book,
            service: StubChatService(reply: "  答案  ", recorder: recorder)
        )

        await viewModel.send("  这是什么意思？ ")

        #expect(viewModel.messages.count == 2)
        #expect(viewModel.messages[0].role == .user)
        #expect(viewModel.messages[0].text == "这是什么意思？")
        #expect(viewModel.messages[1].role == .assistant)
        #expect(viewModel.messages[1].text == "答案")
        #expect(viewModel.messages[1].status == .done)
        #expect(!viewModel.isAnswering)

        let prompt = try #require(recorder.messages.last?.text)
        #expect(prompt.contains("serendipity happens."))
        #expect(prompt.contains("这是什么意思？"))
        #expect(recorder.contextBook?.title == "沉思录")
    }

    @Test func sendSurfacesServiceErrorForRetry() async throws {
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: FailingChatService()
        )

        await viewModel.send("What does it mean?")

        #expect(!viewModel.isAnswering)
        let answer = try #require(viewModel.messages.last)
        #expect(answer.role == .assistant)
        #expect(answer.text.isEmpty)
        guard case .failed(let message) = answer.status else {
            Issue.record("Expected failed status, got \(answer.status)")
            return
        }
        #expect(!message.isEmpty)
    }

    @Test func retryOnlyRetriesTheFailedAnswer() async throws {
        let recorder = Recorder()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: FlakyChatService(reply: "  答案  ", recorder: recorder)
        )

        await viewModel.send("What does it mean?")
        let failed = try #require(viewModel.messages.last)
        let failedID = failed.id
        guard case .failed = failed.status else {
            Issue.record("Expected failed status before retry")
            return
        }

        await viewModel.retry(failedID)

        #expect(viewModel.messages.count == 2)
        #expect(viewModel.messages.last?.id == failedID)
        #expect(viewModel.messages.last?.text == "答案")
        #expect(viewModel.messages.last?.status == .done)
        let retryPrompt = try #require(recorder.messages.last?.text)
        #expect(retryPrompt.contains("Serendipity happens."))
        #expect(retryPrompt.contains("What does it mean?"))
    }

    @Test func followUpKeepsHistoryAndPassageInFirstTurn() async throws {
        let recorder = Recorder()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: StubChatService(reply: "Answer", recorder: recorder)
        )

        await viewModel.send("First?")
        await viewModel.send("Second?")

        #expect(viewModel.messages.count == 4)
        #expect(viewModel.messages[0].role == .user)
        #expect(viewModel.messages[1].role == .assistant)
        #expect(viewModel.messages[2].role == .user)
        #expect(viewModel.messages[3].role == .assistant)

        let secondRequest = try #require(recorder.requests.last)
        #expect(secondRequest.count == 3)
        #expect(secondRequest[0].role == .user)
        #expect(secondRequest[0].text.contains("Serendipity happens."))
        #expect(secondRequest[0].text.contains("First?"))
        #expect(secondRequest[1].role == .assistant)
        #expect(secondRequest[1].text == "Answer")
        #expect(secondRequest[2].role == .user)
        #expect(secondRequest[2].text == "Second?")
    }

    @Test func sendIgnoresBlankQuestion() async {
        let recorder = Recorder()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: StubChatService(reply: "Answer", recorder: recorder)
        )

        await viewModel.send("   ")

        #expect(recorder.requests.isEmpty)
        #expect(viewModel.messages.isEmpty)
        #expect(!viewModel.isAnswering)
    }

    // MARK: - Stop / regenerate

    private final class ControlledChatService: ChatService, @unchecked Sendable {
        let recorder: Recorder?
        private let lock = NSLock()
        private var continuation: AsyncThrowingStream<String, Error>.Continuation?
        private var started = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        init(recorder: Recorder? = nil) {
            self.recorder = recorder
        }

        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            recorder?.record(messages, book: contextBook)
            return AsyncThrowingStream { continuation in
                lock.lock()
                self.continuation = continuation
                self.started = true
                let pending = self.waiters
                self.waiters = []
                lock.unlock()
                for waiter in pending { waiter.resume() }
            }
        }

        func waitUntilStarted() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if started {
                    lock.unlock()
                    continuation.resume()
                } else {
                    waiters.append(continuation)
                    lock.unlock()
                }
            }
        }

        func yield(_ text: String) {
            lock.lock()
            let current = continuation
            lock.unlock()
            current?.yield(text)
        }

        func finish() {
            lock.lock()
            let current = continuation
            continuation = nil
            lock.unlock()
            current?.finish()
        }
    }

    private final class GatedReasoningService: ChatService, @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: AsyncThrowingStream<ChatStreamEvent, Error>.Continuation?
        private var started = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { $0.finish() }
        }

        func replyEvents(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
            AsyncThrowingStream { continuation in
                lock.lock()
                self.continuation = continuation
                started = true
                let pending = waiters
                waiters = []
                lock.unlock()
                for waiter in pending { waiter.resume() }
            }
        }

        func waitUntilStarted() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if started {
                    lock.unlock()
                    continuation.resume()
                } else {
                    waiters.append(continuation)
                    lock.unlock()
                }
            }
        }

        func yield(_ event: ChatStreamEvent) {
            lock.lock()
            let current = continuation
            lock.unlock()
            current?.yield(event)
        }

        func finish() {
            lock.lock()
            let current = continuation
            continuation = nil
            lock.unlock()
            current?.finish()
        }
    }

    private final class SequentialChatService: ChatService, @unchecked Sendable {
        let replies: [String]
        let recorder: Recorder
        private let lock = NSLock()
        private var attempts = 0

        init(replies: [String], recorder: Recorder) {
            self.replies = replies
            self.recorder = recorder
        }

        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            recorder.record(messages, book: contextBook)
            lock.lock()
            let reply = replies.isEmpty ? "" : replies[min(attempts, replies.count - 1)]
            attempts += 1
            lock.unlock()
            return AsyncThrowingStream { continuation in
                continuation.yield(reply)
                continuation.finish()
            }
        }
    }

    private struct PartialFailingChatService: ChatService {
        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { continuation in
                continuation.yield("Partial answer")
                continuation.finish(throwing: URLError(.networkConnectionLost))
            }
        }
    }

    private struct ReasoningStubChatService: ChatService {
        let reasoning: String
        let reply: String
        let recorder: Recorder

        func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
            AsyncThrowingStream { $0.finish() }
        }

        func replyEvents(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
            recorder.record(messages, book: contextBook)
            return AsyncThrowingStream { continuation in
                continuation.yield(.reasoning(reasoning))
                continuation.yield(.text(reply))
                continuation.finish()
            }
        }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    @Test func stopKeepsPartialAnswerAndMarksStopped() async throws {
        let service = ControlledChatService()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: service
        )

        let sendTask = Task { await viewModel.send("Explain") }
        await service.waitUntilStarted()
        service.yield("Partial ")
        let reachedPartial = await waitUntil { viewModel.messages.last?.text == "Partial " }
        #expect(reachedPartial)

        viewModel.stop()

        #expect(!viewModel.isAnswering)
        #expect(viewModel.messages.last?.status == .stopped)
        #expect(viewModel.messages.last?.text == "Partial")

        service.finish()
        await sendTask.value
        #expect(viewModel.messages.count == 2)
    }

    @Test func regenerateReplacesLatestDoneAnswerWithoutDuplicatingTurns() async throws {
        let recorder = Recorder()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: SequentialChatService(replies: ["第一次", "第二次"], recorder: recorder)
        )

        await viewModel.send("What does it mean?")
        let answerID = try #require(viewModel.messages.last?.id)

        await viewModel.regenerate(answerID)

        #expect(viewModel.messages.count == 2)
        #expect(viewModel.messages.last?.id == answerID)
        #expect(viewModel.messages.last?.text == "第二次")
        #expect(viewModel.messages.last?.status == .done)
        #expect(recorder.requests.count == 2)

        let secondRequest = try #require(recorder.requests.last)
        #expect(secondRequest.count == 1)
        #expect(secondRequest[0].role == .user)
        #expect(secondRequest[0].text.contains("Serendipity happens."))
        #expect(secondRequest[0].text.contains("What does it mean?"))
    }

    @Test func failureKeepsPartialAnswerForRetry() async throws {
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: PartialFailingChatService()
        )

        await viewModel.send("Explain")

        let answer = try #require(viewModel.messages.last)
        #expect(answer.text == "Partial answer")
        guard case .failed = answer.status else {
            Issue.record("Expected failed status, got \(answer.status)")
            return
        }
    }

    // MARK: - Reasoning

    @Test func reasoningStreamIsSeparateAndCollapseStateIsRemembered() async throws {
        let recorder = Recorder()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: ReasoningStubChatService(reasoning: "先分析句法", reply: "答案正文", recorder: recorder)
        )

        await viewModel.send("Why?")
        let answer = try #require(viewModel.messages.last)
        #expect(answer.reasoning == "先分析句法")
        #expect(answer.text == "答案正文")
        #expect(answer.status == .done)
        #expect(!viewModel.isReasoningExpanded(answer.id))

        viewModel.toggleReasoning(answer.id)
        #expect(viewModel.isReasoningExpanded(answer.id))

        await viewModel.send("Follow up")
        let secondRequest = try #require(recorder.requests.last)
        #expect(secondRequest.count == 3)
        #expect(secondRequest[1].role == .assistant)
        #expect(secondRequest[1].text == "答案正文")
        #expect(!secondRequest[1].text.contains("先分析句法"))
        #expect(viewModel.isReasoningExpanded(answer.id))

        viewModel.toggleReasoning(answer.id)
        #expect(!viewModel.isReasoningExpanded(answer.id))
    }

    @Test func ssePayloadSeparatesReasoningFromContent() throws {
        let json = #"{"choices":[{"delta":{"reasoning_content":"先想","content":"再答"}}]}"#
        let rawPayload = try DeepSeekChatService.ssePayload(from: Data(json.utf8))
        let payload = try #require(rawPayload)
        #expect(payload.reasoning == "先想")
        #expect(payload.content == "再答")

        let contentOnly = #"{"choices":[{"delta":{"content":"只有正文"}}]}"#
        let rawContentPayload = try DeepSeekChatService.ssePayload(from: Data(contentOnly.utf8))
        let contentPayload = try #require(rawContentPayload)
        #expect(contentPayload.reasoning == nil)
        #expect(contentPayload.content == "只有正文")
    }

    @Test func reasoningAutoExpandsWhileThinkingAndCollapsesWhenAnswerStarts() async throws {
        let service = GatedReasoningService()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: service
        )

        let sendTask = Task { await viewModel.send("Why?") }
        await service.waitUntilStarted()
        service.yield(.reasoning("先分析句法"))
        let reachedReasoning = await waitUntil { viewModel.messages.last?.reasoning == "先分析句法" }
        #expect(reachedReasoning)

        let answerID = try #require(viewModel.messages.last?.id)
        #expect(viewModel.isReasoningExpanded(answerID), "思考中应自动展开，避免对着空白等")

        service.yield(.text("答案正文"))
        let reachedAnswer = await waitUntil { viewModel.messages.last?.text == "答案正文" }
        #expect(reachedAnswer)
        #expect(!viewModel.isReasoningExpanded(answerID), "正文开始后应自动收起让位给答案")

        service.finish()
        await sendTask.value
        #expect(!viewModel.isReasoningExpanded(answerID))
    }

    @Test func reasoningAutoExpandRespectsManualToggle() async throws {
        let service = GatedReasoningService()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: service
        )

        let sendTask = Task { await viewModel.send("Why?") }
        await service.waitUntilStarted()
        service.yield(.reasoning("先分析句法"))
        let reachedReasoning = await waitUntil { viewModel.messages.last?.reasoning == "先分析句法" }
        #expect(reachedReasoning)

        let answerID = try #require(viewModel.messages.last?.id)
        viewModel.toggleReasoning(answerID)
        #expect(!viewModel.isReasoningExpanded(answerID), "用户手动收起后，继续流式推理也不应强行弹开")

        service.yield(.text("答案正文"))
        let reachedAnswer = await waitUntil { viewModel.messages.last?.text == "答案正文" }
        #expect(reachedAnswer)
        #expect(!viewModel.isReasoningExpanded(answerID))

        viewModel.toggleReasoning(answerID)
        #expect(viewModel.isReasoningExpanded(answerID))
        service.finish()
        await sendTask.value
        #expect(viewModel.isReasoningExpanded(answerID), "用户手动展开后应保持展开")
    }

    @Test func stoppedPartialAnswerStaysInFollowUpContext() async throws {
        let recorder = Recorder()
        let service = ControlledChatService(recorder: recorder)
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: service
        )

        let first = Task { await viewModel.send("First?") }
        await service.waitUntilStarted()
        service.yield("Partial answer")
        let reached = await waitUntil { viewModel.messages.last?.text == "Partial answer" }
        #expect(reached)
        viewModel.stop()
        service.finish()
        await first.value

        let second = Task { await viewModel.send("Second?") }
        let requested = await waitUntil { recorder.requests.count == 2 }
        #expect(requested)
        let request = try #require(recorder.requests.last)
        #expect(request.count == 3)
        #expect(request[1].role == .assistant)
        #expect(request[1].text == "Partial answer")
        #expect(request[2].role == .user)
        #expect(request[2].text == "Second?")

        try? await Task.sleep(for: .milliseconds(30))
        service.yield("Second answer")
        let gotSecond = await waitUntil { viewModel.messages.last?.text == "Second answer" }
        #expect(gotSecond)
        service.finish()
        await second.value
    }

    @Test func stopTrimsDanglingMarkdownMarkers() async throws {
        let service = ControlledChatService()
        let viewModel = AskAIViewModel(
            selectedText: "Serendipity happens.",
            book: nil,
            service: service
        )

        let sendTask = Task { await viewModel.send("Explain") }
        await service.waitUntilStarted()
        service.yield("The passage turns here.\n\n###")
        let reached = await waitUntil { viewModel.messages.last?.text.hasSuffix("###") == true }
        #expect(reached)

        viewModel.stop()

        #expect(viewModel.messages.last?.status == .stopped)
        #expect(viewModel.messages.last?.text == "The passage turns here.")
        service.finish()
        await sendTask.value
    }
}

struct AskAIMarkdownTests {
    @Test func parsesFencedCodeBlockWithLanguage() {
        let source = """
        Before

        ```swift
        let x = 1
        print(x)
        ```

        After
        """
        let expected: [AskAIMarkdown.Block] = [
            .paragraph("Before"),
            .code(language: "swift", code: "let x = 1\nprint(x)"),
            .paragraph("After"),
        ]
        #expect(AskAIMarkdown.parse(source) == expected)
    }

    @Test func keepsUnclosedFenceAsCodeWhileStreaming() {
        let expected: [AskAIMarkdown.Block] = [
            .paragraph("Intro"),
            .code(language: "python", code: "print(1)"),
        ]
        #expect(AskAIMarkdown.parse("Intro\n```python\nprint(1)") == expected)
    }

    @Test func parsesHeadingNestedListsQuoteAndDivider() {
        let source = """
        ## 要点
        - 第一
          - 子项
        - 第二
        1. 甲
        2. 乙
        > 引用
        ---
        """
        let expected: [AskAIMarkdown.Block] = [
            .heading("要点"),
            .list(ordered: false, items: [
                AskAIMarkdown.ListItem(marker: "•", text: "第一", level: 0),
                AskAIMarkdown.ListItem(marker: "•", text: "子项", level: 1),
                AskAIMarkdown.ListItem(marker: "•", text: "第二", level: 0),
            ]),
            .list(ordered: true, items: [
                AskAIMarkdown.ListItem(marker: "1.", text: "甲", level: 0),
                AskAIMarkdown.ListItem(marker: "2.", text: "乙", level: 0),
            ]),
            .quote("引用"),
            .divider,
        ]
        #expect(AskAIMarkdown.parse(source) == expected)
    }

    @Test func parsesTableAndPadsShortRows() {
        let source = """
        | 术语 | 含义 |
        | --- | --- |
        | 熵 | 无序程度 |
        | 隐喻 |
        """
        let expected: [AskAIMarkdown.Block] = [
            .table(
                headers: ["术语", "含义"],
                rows: [
                    ["熵", "无序程度"],
                    ["隐喻", ""],
                ]
            ),
        ]
        #expect(AskAIMarkdown.parse(source) == expected)
    }

    @Test func trimsDanglingMarkdownMarkersAtStop() {
        #expect(AskAIMarkdown.trimIncompleteTrailingMarkup("正文\n\n###") == "正文")
        #expect(AskAIMarkdown.trimIncompleteTrailingMarkup("正文\n**") == "正文")
        #expect(AskAIMarkdown.trimIncompleteTrailingMarkup("Intro\n```python\nprint(1)\n```") == "Intro\n```python\nprint(1)")
        #expect(AskAIMarkdown.trimIncompleteTrailingMarkup("第一段\n\n第二段") == "第一段\n\n第二段")
    }
}
