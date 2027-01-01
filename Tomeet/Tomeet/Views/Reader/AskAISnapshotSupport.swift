#if DEBUG
import Foundation
import SwiftUI

/// 仅供截图/走查的「问AI」状态夹具（仅 DEBUG，启动参数触发，不影响生产路径）。
///
/// 启动方式：
/// `xcrun simctl launch <udid> com.ivy.Tomeet --ui-snapshot-reader --ui-snapshot-ask-ai --ui-snapshot-ask-ai-state=<state>`
/// 状态：empty / thinking / reasoning / reasoning-expanded / streaming / done / long / stopped /
///       failed / failed-partial / followup / scrolled
/// 另可叠加：
/// `--ui-snapshot-ask-ai-passage=long` 覆盖选中原文为长段落
/// `--ui-snapshot-ask-ai-detent=medium` 以 medium 档打开
/// `--ui-snapshot-ask-ai-focus` 自动聚焦输入框（看键盘布局）
/// `--ui-snapshot-ask-ai-prefill` 输入框预填问题（看发送键）
/// `--ui-snapshot-ask-ai-run=<stream|reasoning|stop|regenerate|followup|fail>` 走真实发送/停止/重生成流程
enum AskAISnapshot {
    enum State: String {
        case empty
        case thinking
        case reasoning
        case reasoningExpanded = "reasoning-expanded"
        case streaming
        case done
        case long
        case stopped
        case failed
        case failedPartial = "failed-partial"
        case followup
        case scrolled
        case code
        case table
        case tableWide = "table-wide"
    }

    enum Run: String {
        case stream
        case longStream = "longstream"
        case reasoning
        case stop
        case regenerate
        case followup
        case fail
        case quick
        case submit
    }

    struct Config {
        let state: State
        let run: Run?
        let passage: String?
        let preferredDetent: PresentationDetent
        let expandContext: Bool
        let autoFocus: Bool
        let clearsInput: Bool
        let prefill: String?
        let seedMessages: [AskAIMessage]
        let expandedReasoningIDs: Set<UUID>
        let scrollToLatestOnAppear: Bool

        var snapshotService: AskAISnapshotService? {
            guard let run else { return nil }
            switch run {
            case .stream, .quick, .submit:
                return AskAISnapshotService(
                    replies: [AskAISnapshot.streamingAnswer],
                    reasoning: "",
                    chunkDelay: .milliseconds(70)
                )
            case .longStream:
                return AskAISnapshotService(
                    replies: [AskAISnapshot.longAnswer],
                    reasoning: "",
                    chunkDelay: .milliseconds(35)
                )
            case .reasoning:
                return AskAISnapshotService(
                    replies: [AskAISnapshot.streamingAnswer],
                    reasoning: AskAISnapshot.reasoningText,
                    chunkDelay: .milliseconds(90)
                )
            case .stop:
                return AskAISnapshotService(
                    replies: [AskAISnapshot.longAnswer],
                    reasoning: "",
                    chunkDelay: .milliseconds(100)
                )
            case .regenerate:
                return AskAISnapshotService(
                    replies: [AskAISnapshot.regeneratedAnswer],
                    reasoning: "",
                    chunkDelay: .milliseconds(90)
                )
            case .followup:
                return AskAISnapshotService(
                    replies: [AskAISnapshot.followupAnswerOne, AskAISnapshot.followupAnswerTwo],
                    reasoning: "",
                    chunkDelay: .milliseconds(35)
                )
            case .fail:
                return AskAISnapshotService(
                    replies: [""],
                    reasoning: "",
                    chunkDelay: .milliseconds(20),
                    fails: true
                )
            }
        }
    }

    static func config(for request: AskAIRequest) -> Config? {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--ui-snapshot-ask-ai") else { return nil }
        let state = value(prefix: "--ui-snapshot-ask-ai-state=", in: args)
            .flatMap(State.init(rawValue:)) ?? .empty
        let run = value(prefix: "--ui-snapshot-ask-ai-run=", in: args).flatMap(Run.init(rawValue:))
        let passage = value(prefix: "--ui-snapshot-ask-ai-passage=", in: args) == "long"
            ? longPassage
            : nil
        let detentArg = value(prefix: "--ui-snapshot-ask-ai-detent=", in: args)
        let preferredDetent: PresentationDetent
        if detentArg == "medium" {
            preferredDetent = .medium
        } else if detentArg == "large" {
            preferredDetent = .large
        } else {
            preferredDetent = (state == .empty && run == nil) ? .medium : .large
        }
        let expandContext = args.contains("--ui-snapshot-ask-ai-context-expanded")
        let expandReasoning = args.contains("--ui-snapshot-ask-ai-expand-reasoning")
        let autoFocus = args.contains("--ui-snapshot-ask-ai-focus")
        let clearsInput = args.contains("--ui-snapshot-ask-ai-clear")
        let prefill = args.contains("--ui-snapshot-ask-ai-prefill")
            ? "What does this sentence mean?" : nil

        var seedMessages: [AskAIMessage] = []
        var expanded: Set<UUID> = []
        var scrollToLatest = false
        _ = request

        switch state {
        case .empty:
            break
        case .thinking:
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this sentence"),
                AskAIMessage(role: .assistant, text: "", status: .streaming),
            ]
        case .reasoning, .reasoningExpanded:
            let assistantID = UUID()
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this sentence"),
                AskAIMessage(
                    id: assistantID,
                    role: .assistant,
                    text: "",
                    reasoning: reasoningText,
                    status: .streaming
                ),
            ]
            if state == .reasoningExpanded { expanded.insert(assistantID) }
        case .streaming:
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this sentence"),
                AskAIMessage(
                    role: .assistant,
                    text: """
                    This sentence is doing two things at once:

                    - It **sets the scene** with a concrete physical detail.
                    - It quietly hints at what the narrator is about to realize.

                    > The concrete detail matters because
                    """,
                    status: .streaming
                ),
            ]
        case .done:
            let answerID = UUID()
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this sentence"),
                AskAIMessage(
                    id: answerID,
                    role: .assistant,
                    text: streamingAnswer,
                    reasoning: reasoningText,
                    status: .done
                ),
            ]
            if expandReasoning { expanded.insert(answerID) }
        case .long:
            let answerID = UUID()
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this passage and give me an example"),
                AskAIMessage(
                    id: answerID,
                    role: .assistant,
                    text: longAnswer,
                    reasoning: reasoningText,
                    status: .done
                ),
            ]
            if expandReasoning { expanded.insert(answerID) }
        case .stopped:
            let assistantID = UUID()
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this sentence"),
                AskAIMessage(
                    id: assistantID,
                    role: .assistant,
                    text: "The sentence sets the scene with a physical detail, and then",
                    reasoning: reasoningText,
                    status: .stopped
                ),
            ]
            _ = assistantID
        case .failed:
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this sentence"),
                AskAIMessage(role: .assistant, text: "", status: .failed(unreachableErrorText)),
            ]
        case .failedPartial:
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this sentence"),
                AskAIMessage(
                    role: .assistant,
                    text: "The sentence sets the scene with a physical detail",
                    status: .failed(unreachableErrorText)
                ),
            ]
        case .followup:
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this sentence"),
                AskAIMessage(role: .assistant, text: followupAnswerOne, status: .done),
                AskAIMessage(role: .user, text: "Can you give me a concrete example?"),
                AskAIMessage(role: .assistant, text: followupAnswerTwo, reasoning: reasoningText, status: .done),
            ]
        case .scrolled:
            seedMessages = [
                AskAIMessage(role: .user, text: "Explain this passage and give me an example"),
                AskAIMessage(role: .assistant, text: longAnswer, reasoning: reasoningText, status: .done),
                AskAIMessage(role: .user, text: "Can you make it shorter?"),
                AskAIMessage(role: .assistant, text: followupAnswerTwo, status: .done),
            ]
            scrollToLatest = true
        case .code:
            seedMessages = [
                AskAIMessage(role: .user, text: "Show me an example in code"),
                AskAIMessage(
                    role: .assistant,
                    text: """
                    Here is a compact version:

                    ```swift
                    struct ReadingNote {
                        let passage: String
                        let insight: String
                        func summary() -> String { "\\(passage.prefix(24))… — \\(insight)" }
                        func debugDescription() -> String { "\\(passage.count) characters, \\(insight.count) characters in the insight" }
                    }
                    ```

                    And a bare block:

                    ```
                    curl -s https://example.com/api/v1/reading-notes?limit=50&include=passages,insights
                    ```
                    """,
                    status: .done
                ),
            ]
        case .tableWide:
            seedMessages = [
                AskAIMessage(role: .user, text: "Put the four readings side by side"),
                AskAIMessage(
                    role: .assistant,
                    text: """
                    ### Four readings

                    | Reading | Focus | Evidence | Takeaway |
                    | --- | --- | --- | --- |
                    | Literal | What happens | The glasses come off | A small physical action |
                    | Emotional | What it costs | The pause before speaking | Composure is bought |
                    | Structural | Where it sits | Right before the turn | It sets up the reveal |
                    | Thematic | What it means | Nothing is named directly | Restraint carries meaning |
                    """,
                    status: .done
                ),
            ]
        case .table:
            seedMessages = [
                AskAIMessage(role: .user, text: "Compare the three phrases in a table"),
                AskAIMessage(
                    role: .assistant,
                    text: """
                    ### At a glance

                    | Element | Literal meaning | Emotional job |
                    | --- | --- | --- |
                    | Gesture | Removes the glasses | Buys a moment of composure |
                    | Pace | Short clause, plain words | Slows down before the turn |
                    | Silence | Nothing named directly | Invites the reader to infer |

                    The table shows how the literal surface and the emotional job diverge.
                    """,
                    status: .done
                ),
            ]
        }

        return Config(
            state: state,
            run: run,
            passage: passage,
            preferredDetent: preferredDetent,
            expandContext: expandContext,
            autoFocus: autoFocus,
            clearsInput: clearsInput,
            prefill: prefill,
            seedMessages: seedMessages,
            expandedReasoningIDs: expanded,
            scrollToLatestOnAppear: scrollToLatest
        )
    }

    private static func value(prefix: String, in args: [String]) -> String? {
        guard let arg = args.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        return String(arg.dropFirst(prefix.count))
    }

    // MARK: - 自动流程（走真实 viewModel 路径）

    @MainActor
    static func automate(
        _ config: Config,
        viewModel: AskAIViewModel,
        focusInput: @escaping @MainActor () -> Void,
        clearInput: @escaping @MainActor () -> Void,
        sendQuickPrompt: @escaping @MainActor () -> Void,
        submitInput: @escaping @MainActor () -> Void
    ) async {
        if config.autoFocus {
            try? await Task.sleep(for: .milliseconds(700))
            focusInput()
        }
        if config.clearsInput {
            try? await Task.sleep(for: .milliseconds(2000))
            clearInput()
        }
        guard let run = config.run else { return }
        try? await Task.sleep(for: .milliseconds(500))
        switch run {
        case .quick:
            sendQuickPrompt()
        case .submit:
            try? await Task.sleep(for: .milliseconds(900))
            submitInput()
        case .stream, .longStream, .reasoning, .fail, .followup:
            await viewModel.send("Explain this sentence")
            if run == .followup {
                try? await Task.sleep(for: .milliseconds(300))
                await viewModel.send("Can you give me a concrete example?")
            }
        case .stop:
            let sendTask = Task { @MainActor in
                await viewModel.send("Explain this passage and give me an example")
            }
            try? await Task.sleep(for: .milliseconds(1500))
            viewModel.stop()
            await sendTask.value
        case .regenerate:
            viewModel.loadSnapshot(
                messages: [
                    AskAIMessage(role: .user, text: "Explain this sentence"),
                    AskAIMessage(role: .assistant, text: "First answer.", status: .done),
                ]
            )
            try? await Task.sleep(for: .milliseconds(600))
            if let answerID = viewModel.messages.last?.id {
                await viewModel.regenerate(answerID)
            }
        }
    }

    // MARK: - 夹具文案

    static let unreachableErrorText = "I couldn't reach the AI service. Check your connection and send again."

    static let longPassage = "It was the best of times, it was the worst of times, it was the age of wisdom, it was the age of foolishness, it was the epoch of belief, it was the epoch of incredulity, it was the season of Light, it was the season of Darkness."

    static let reasoningText = """
    The question asks about a short sentence, so I should first identify its literal meaning, then unpack the imagery and the contrast inside it. The word "eyeglass" is concrete; the sentence probably uses it to show a small gesture or habit. I'll keep the explanation concise and tie it back to the surrounding paragraph.
    """

    static let streamingAnswer = """
    This sentence is doing two things at once:

    - It **sets the scene** with a concrete physical detail.
    - It quietly hints at what the narrator is about to realize.

    > The concrete detail matters because it anchors the abstract feeling that follows.

    ### Why it matters

    The phrasing is deliberately plain, so the reader notices the object before the emotion.
    """

    static let regeneratedAnswer = """
    A second, tighter reading of the same sentence:

    1. It grounds the scene in a small physical action.
    2. It lets the emotional turn arrive without explanation.

    The restraint is the point.
    """

    static let followupAnswerOne = """
    This sentence is doing two things at once:

    - It **sets the scene** with a concrete physical detail.
    - It quietly hints at what the narrator is about to realize.

    > The concrete detail matters because it anchors the abstract feeling that follows.
    """

    static let followupAnswerTwo = """
    Yes. Imagine someone taking off their glasses before saying something difficult: the small gesture buys a second of composure and signals that the next sentence costs them something.
    """

    static let longAnswer = """
    ## Short answer

    The passage uses a concrete physical detail to carry an emotional turn. Instead of naming the feeling directly, it lets the reader watch the gesture and infer what it costs.

    ### What the sentence is doing

    - **Anchors the scene** in a small, visible action.
    - **Slows the pace** right before the emotional beat.
    - **Leaves room** for the reader to supply the feeling.

    > The most important information is what the sentence refuses to state.

    ### A concrete example

    Suppose a character takes off their glasses before reading a letter. The gesture tells you the letter matters before a single word is quoted.

    ```swift
    struct ReadingNote {
        let passage: String
        let insight: String
        func summary() -> String { "\\(passage.prefix(24))… — \\(insight)" }
    }
    ```

    ### At a glance

    | Element | Literal meaning | Emotional job |
    | --- | --- | --- |
    | Gesture | Removes the glasses | Buys a moment of composure |
    | Pace | Short clause, plain words | Slows down before the turn |
    | Silence | Nothing named directly | Invites the reader to infer |

    The effect depends on restraint: the sentence does not explain the feeling, so the gesture has to carry it.
    """

    static let followupQuestion = "Can you give me a concrete example?"
}

/// 走查用脚本服务：按块吐出夹具文本，可模拟失败、推理与多轮。
struct AskAISnapshotService: ChatService {
    let replies: [String]
    let reasoning: String
    let chunkDelay: Duration
    let fails: Bool
    private let counter = Counter()

    init(replies: [String], reasoning: String, chunkDelay: Duration, fails: Bool = false) {
        self.replies = replies
        self.reasoning = reasoning
        self.chunkDelay = chunkDelay
        self.fails = fails
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func next() -> Int {
            lock.lock()
            defer { lock.unlock() }
            let current = value
            value += 1
            return current
        }
    }

    func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
        let stream = replyEvents(to: messages, contextBook: contextBook)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in stream {
                        if case .text(let chunk) = event {
                            continuation.yield(chunk)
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

    func replyEvents(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<ChatStreamEvent, Error> {
        let counter = counter
        let replies = replies
        let reasoning = reasoning
        let delay = chunkDelay
        let fails = fails
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let attempt = counter.next()
                    if fails {
                        try? await Task.sleep(for: .milliseconds(350))
                        continuation.finish(throwing: URLError(.notConnectedToInternet))
                        return
                    }
                    if !reasoning.isEmpty {
                        for chunk in Self.chunks(of: reasoning, size: 18) {
                            try Task.checkCancellation()
                            if delay > .zero { try? await Task.sleep(for: delay) }
                            continuation.yield(.reasoning(chunk))
                        }
                    }
                    let reply = replies[min(attempt, max(replies.count - 1, 0))]
                    for chunk in Self.chunks(of: reply, size: 14) {
                        try Task.checkCancellation()
                        if delay > .zero { try? await Task.sleep(for: delay) }
                        continuation.yield(.text(chunk))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func chunks(of text: String, size: Int) -> [String] {
        guard !text.isEmpty else { return [] }
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if current.count >= size {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
#endif
