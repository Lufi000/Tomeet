import Observation
import SwiftUI
import UIKit

/// One requested "Ask AI" about the sentence selected in the reader.
struct AskAIRequest: Identifiable {
    let id = UUID()
    let text: String
}

/// Builds the user message so the selected sentence is always part of the model context.
enum AskAIPrompt {
    static func make(selectedText: String, question: String) -> String {
        """
        Answer the reader's question about this passage from the book in the reader's language.

        Passage:
        \(selectedText)

        Question: \(question)
        """
    }
}

/// One message in the Ask AI conversation.
struct AskAIMessage: Identifiable, Equatable {
    enum Status: Equatable {
        case streaming
        case done
        case failed(String)
    }

    let id: UUID
    let role: ChatRole
    var text: String
    var status: Status

    init(id: UUID = UUID(), role: ChatRole, text: String, status: Status = .done) {
        self.id = id
        self.role = role
        self.text = text
        self.status = status
    }
}

@MainActor
@Observable
final class AskAIViewModel {
    let selectedText: String
    let book: Book?
    private(set) var messages: [AskAIMessage] = []

    private let service: any ChatService
    private var requestToken = 0

    init(selectedText: String, book: Book?, service: any ChatService) {
        self.selectedText = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.book = book
        self.service = service
    }

    var isAnswering: Bool {
        messages.contains { $0.role == .assistant && $0.status == .streaming }
    }

    func send(_ question: String) async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !selectedText.isEmpty, !isAnswering else { return }
        messages.append(AskAIMessage(role: .user, text: trimmed))
        messages.append(AskAIMessage(role: .assistant, text: "", status: .streaming))
        await runTurn(at: messages.count - 1)
    }

    /// Retries only the failed answer, keeping the rest of the conversation intact.
    func retry(_ messageID: UUID) async {
        guard !isAnswering,
              let index = messages.firstIndex(where: { $0.id == messageID }),
              messages[index].role == .assistant,
              case .failed = messages[index].status
        else { return }
        messages[index].text = ""
        messages[index].status = .streaming
        await runTurn(at: index)
    }

    private func runTurn(at index: Int) async {
        requestToken += 1
        let token = requestToken
        let messageID = messages[index].id
        let stream = service.replyStream(to: requestMessages(upTo: index), contextBook: book)
        do {
            for try await chunk in stream {
                guard !Task.isCancelled, token == requestToken else {
                    if token == requestToken { settleInterrupted(messageID) }
                    return
                }
                update(messageID) { $0.text += chunk }
            }
            guard !Task.isCancelled, token == requestToken else {
                if token == requestToken { settleInterrupted(messageID) }
                return
            }
            let text = currentText(for: messageID).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                update(messageID) { $0.status = .failed(Self.unreachableMessage) }
            } else {
                update(messageID) {
                    $0.text = text
                    $0.status = .done
                }
            }
        } catch is CancellationError {
            guard token == requestToken, isStreaming(messageID) else { return }
            settleInterrupted(messageID)
        } catch {
            guard token == requestToken else { return }
            let failure = (error as? ChatServiceError)?.localizedDescription ?? Self.unreachableMessage
            update(messageID) { $0.status = .failed(failure) }
        }
    }

    /// Rebuilds the model-facing conversation up to `index`. The selected sentence
    /// rides along with the first user turn so follow-ups stay grounded in the passage.
    private func requestMessages(upTo index: Int) -> [ChatMessage] {
        var result: [ChatMessage] = []
        var hasPassage = false
        for message in messages.prefix(index + 1) {
            switch message.role {
            case .user:
                let text: String
                if hasPassage {
                    text = message.text
                } else {
                    text = AskAIPrompt.make(selectedText: selectedText, question: message.text)
                    hasPassage = true
                }
                result.append(ChatMessage(role: .user, text: text))
            case .assistant:
                guard message.status == .done, !message.text.isEmpty else { continue }
                result.append(ChatMessage(role: .assistant, text: message.text))
            }
        }
        return result
    }

    private func settleInterrupted(_ id: UUID) {
        update(id) { message in
            let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                message.status = .failed(Self.unreachableMessage)
            } else {
                message.text = trimmed
                message.status = .done
            }
        }
    }

    private func update(_ id: UUID, _ mutate: (inout AskAIMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        mutate(&messages[index])
    }

    private func currentText(for id: UUID) -> String {
        messages.first(where: { $0.id == id })?.text ?? ""
    }

    private func isStreaming(_ id: UUID) -> Bool {
        messages.first(where: { $0.id == id })?.status == .streaming
    }

    private static var unreachableMessage: String {
        String(localized: "I couldn't reach the AI service. Check your connection and send again.")
    }
}

/// Lightweight "Ask AI" panel for the sentence selected in the reader.
struct AskAISheet: View {
    @State private var viewModel: AskAIViewModel
    @State private var input = ""
    @State private var detent: PresentationDetent = .large
    @State private var pendingAction: PendingAction?
    @State private var runID = 0
    @State private var isFollowingBottom = true
    @State private var userIsScrolling = false
    @FocusState private var inputFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(request: AskAIRequest, book: Book?, service: any ChatService) {
        _viewModel = State(initialValue: AskAIViewModel(
            selectedText: request.text,
            book: book,
            service: service
        ))
    }

    private enum PendingAction: Equatable {
        case send(String)
        case retry(UUID)
    }

    private struct TaskKey: Equatable {
        let action: PendingAction?
        let run: Int
    }

    private var quickPrompts: [String] {
        [
            String(localized: "Explain this sentence"),
            String(localized: "Analyze the grammar"),
            String(localized: "Add background context"),
        ]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                contextCard
                conversation
                inputBar
            }
            .background(Theme.canvas)
            .navigationTitle("Ask AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .task(id: TaskKey(action: pendingAction, run: runID)) {
            switch pendingAction {
            case .send(let question):
                await viewModel.send(question)
            case .retry(let messageID):
                await viewModel.retry(messageID)
            case nil:
                break
            }
        }
    }

    // MARK: - Context

    /// The selected sentence is pinned above the conversation and stays in the model context.
    private var contextCard: some View {
        VStack(alignment: .leading, spacing: Spacing.halfStep) {
            Text("Selected text")
                .tText(.meta)
            Text(viewModel.selectedText)
                .tText(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(Theme.fill)
        )
        .padding(.horizontal, Spacing.sm)
        .padding(.top, Spacing.xs)
        .padding(.bottom, Spacing.halfStep)
    }

    // MARK: - Conversation

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.md) {
                    if viewModel.messages.isEmpty {
                        promptList
                    } else {
                        ForEach(viewModel.messages) { message in
                            AskAIMessageRow(message: message) { messageID in
                                start(.retry(messageID))
                            }
                            .id(message.id)
                        }
                    }
                }
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.sm)
            }
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture { inputFocused = false }
            .onChange(of: viewModel.messages) { old, new in
                guard isFollowingBottom else { return }
                scrollToBottom(proxy, animated: new.count != old.count)
            }
            .onChange(of: inputFocused) { _, focused in
                guard focused, isFollowingBottom else { return }
                scrollToBottom(proxy, animated: true)
            }
            .onScrollPhaseChange { _, phase in
                userIsScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.bottom
                    - geometry.contentOffset.y - geometry.containerSize.height
            } action: { _, distanceFromBottom in
                if userIsScrolling || distanceFromBottom <= 0 {
                    isFollowingBottom = distanceFromBottom <= Spacing.lg
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let lastID = viewModel.messages.last?.id else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(lastID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(lastID, anchor: .bottom)
        }
    }

    /// Empty state: quick prompts as tappable cards that send immediately.
    private var promptList: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Suggested Questions")
                .tText(.meta)
            ForEach(quickPrompts, id: \.self) { prompt in
                Button {
                    start(.send(prompt))
                } label: {
                    HStack(alignment: .top, spacing: Spacing.sm) {
                        Text(prompt)
                            .tText(.body)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .tIcon(IconRole.badge)
                            .foregroundStyle(Theme.accent)
                            .accessibilityHidden(true)
                    }
                    .padding(Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                            .fill(Theme.fill)
                    )
                }
                .buttonStyle(.pressable)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Input

    private var inputBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(alignment: .bottom, spacing: Spacing.xs) {
                TextField("Ask a question about this passage…", text: $input, axis: .vertical)
                    .font(.app(.body))
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .foregroundStyle(Theme.ink)
                    .padding(.leading, Spacing.sm)
                    .padding(.trailing, canSend ? 0 : Spacing.sm)
                    .padding(.vertical, Spacing.xs)
                    .frame(minHeight: ReadingStats.minimumHitTarget)
                    .onSubmit { submit() }

                if canSend {
                    TIconButton(systemName: "arrow.up", action: submit)
                        .accessibilityLabel("Send message")
                        .padding(.trailing, Spacing.halfStep)
                }
            }
            .padding(.vertical, Spacing.halfStep)
            .background(
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                    .fill(Theme.fill)
            )
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
        }
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !viewModel.isAnswering
    }

    private func submit() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !viewModel.isAnswering else { return }
        // 持焦的 TextField 会忽略外部对 binding 的写入，先失焦再清空，随后恢复焦点。
        inputFocused = false
        input = ""
        Task { @MainActor in inputFocused = true }
        start(.send(question))
    }

    private func start(_ action: PendingAction) {
        guard !viewModel.isAnswering else { return }
        pendingAction = action
        runID += 1
    }
}

private struct AskAIMessageRow: View {
    let message: AskAIMessage
    let onRetry: (UUID) -> Void

    @State private var didCopy = false

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: Spacing.xl)
                Text(message.text)
                    .tText(.body, color: Theme.onAccent)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xs)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                            .fill(Theme.accentFill)
                    )
            }
        case .assistant:
            assistantContent
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var assistantContent: some View {
        switch message.status {
        case .streaming:
            if message.text.isEmpty {
                HStack(spacing: Spacing.xs) {
                    ProgressView()
                        .tint(Theme.accent)
                    Text("Thinking…")
                        .tText(.hint)
                }
            } else {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    answerText
                        .font(.app(.body))
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.accent)
                }
            }
        case .done:
            VStack(alignment: .leading, spacing: Spacing.halfStep) {
                answerText
                    .font(.app(.body))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                copyButton
            }
        case .failed(let errorMessage):
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(errorMessage)
                    .tText(.secondary)
                TButton("Retry", style: .secondary) {
                    onRetry(message.id)
                }
            }
        }
    }

    /// AI 回复按 Markdown 渲染（斜体/粗体/列表），解析失败回退纯文本。
    private var answerText: Text {
        if let attributed = try? AttributedString(markdown: message.text) {
            return Text(attributed)
        }
        return Text(message.text)
    }

    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = message.text
            didCopy = true
        } label: {
            HStack(spacing: Spacing.halfStep) {
                Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    .tIcon(IconRole.badge, weight: .semibold)
                Text(didCopy ? String(localized: "Copied") : String(localized: "Copy"))
                    .tText(.meta, color: Theme.accent)
            }
            .padding(.vertical, Spacing.halfStep)
            .padding(.trailing, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }
}
