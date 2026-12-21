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
}
