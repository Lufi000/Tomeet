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
        case stopped
        case failed(String)
    }

    let id: UUID
    let role: ChatRole
    var text: String
    var reasoning: String
    var status: Status

    init(
        id: UUID = UUID(),
        role: ChatRole,
        text: String,
        reasoning: String = "",
        status: Status = .done
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.status = status
    }
}

@MainActor
@Observable
final class AskAIViewModel {
    let selectedText: String
    let book: Book?
    private(set) var messages: [AskAIMessage] = []
    /// 用户手动展开 / 收起的推理区；行视图滚出屏幕再回来也不会丢。
    /// 未手动操作时：思考中自动展开，正文一开始就自动收起。
    private(set) var expandedReasoningIDs: Set<UUID> = []
    private var collapsedReasoningIDs: Set<UUID> = []

    private let service: any ChatService
    private var requestToken = 0
    private var activeTask: Task<Void, Never>?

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
        guard let index = messages.firstIndex(where: { $0.id == messageID }),
              case .failed = messages[index].status
        else { return }
        await regenerate(messageID)
    }

    /// Re-runs the latest answer in place: works for done, stopped, and failed answers.
    func regenerate(_ messageID: UUID) async {
        guard !isAnswering,
              let index = messages.firstIndex(where: { $0.id == messageID }),
              messages[index].role == .assistant,
              index == messages.count - 1,
              messages[index].status != .streaming
        else { return }
        messages[index].text = ""
        messages[index].reasoning = ""
        messages[index].status = .streaming
        expandedReasoningIDs.remove(messageID)
        collapsedReasoningIDs.remove(messageID)
        await runTurn(at: index)
    }

    /// Stops the in-flight answer and keeps whatever has already streamed in.
    func stop() {
        guard let index = messages.lastIndex(where: { $0.role == .assistant && $0.status == .streaming }) else {
            return
        }
        requestToken += 1
        activeTask?.cancel()
        activeTask = nil
        messages[index].text = AskAIMarkdown.trimIncompleteTrailingMarkup(messages[index].text)
        messages[index].reasoning = AskAIMarkdown.trimIncompleteTrailingMarkup(messages[index].reasoning)
        messages[index].status = .stopped
    }

    func toggleReasoning(_ messageID: UUID) {
        if isReasoningExpanded(messageID) {
            expandedReasoningIDs.remove(messageID)
            collapsedReasoningIDs.insert(messageID)
        } else {
            expandedReasoningIDs.insert(messageID)
            collapsedReasoningIDs.remove(messageID)
        }
    }

    func isReasoningExpanded(_ messageID: UUID) -> Bool {
        if expandedReasoningIDs.contains(messageID) { return true }
        if collapsedReasoningIDs.contains(messageID) { return false }
        guard let message = messages.first(where: { $0.id == messageID }) else { return false }
        // 模型在思考但还没开始作答时，把思考过程直接摊开：用户能看见进展，不会对着空白等。
        return message.status == .streaming && message.text.isEmpty && !message.reasoning.isEmpty
    }

    private func runTurn(at index: Int) async {
        requestToken += 1
        let token = requestToken
        let messageID = messages[index].id
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.consume(at: index, messageID: messageID, token: token)
        }
        activeTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if requestToken == token {
            activeTask = nil
        }
    }

    private func consume(at index: Int, messageID: UUID, token: Int) async {
        // 在创建网络请求前再确认一次：刚发出就被停止/离开页面时不再浪费一次请求。
        guard !Task.isCancelled, token == requestToken, isStreaming(messageID) else { return }
        let stream = service.replyEvents(to: requestMessages(upTo: index), contextBook: book)
        do {
            for try await event in stream {
                guard !Task.isCancelled, token == requestToken else {
                    if token == requestToken { settleInterrupted(messageID) }
                    return
                }
                switch event {
                case .text(let chunk):
                    update(messageID) { $0.text += chunk }
                case .reasoning(let chunk):
                    update(messageID) { $0.reasoning += chunk }
                }
            }
            guard !Task.isCancelled, token == requestToken else {
                if token == requestToken { settleInterrupted(messageID) }
                return
            }
            let text = currentText(for: messageID).trimmingCharacters(in: .whitespacesAndNewlines)
            let reasoning = currentReasoning(for: messageID).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                update(messageID) {
                    $0.reasoning = reasoning
                    $0.status = .failed(Self.unreachableMessage)
                }
            } else {
                update(messageID) {
                    $0.text = text
                    $0.reasoning = reasoning
                    $0.status = .done
                }
            }
        } catch is CancellationError {
            guard token == requestToken, isStreaming(messageID) else { return }
            settleInterrupted(messageID)
        } catch {
            guard token == requestToken else { return }
            let failure = (error as? ChatServiceError)?.localizedDescription ?? Self.unreachableMessage
            update(messageID) {
                let partialText = AskAIMarkdown.trimIncompleteTrailingMarkup($0.text)
                let partialReasoning = AskAIMarkdown.trimIncompleteTrailingMarkup($0.reasoning)
                $0.text = partialText
                $0.reasoning = partialReasoning
                $0.status = .failed(failure)
            }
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
                // 已停止但已有正文的回复也保留进上下文，追问时模型知道自己刚才说到哪。
                let included: Bool
                switch message.status {
                case .done, .stopped: included = true
                case .streaming, .failed: included = false
                }
                let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard included, !text.isEmpty else { continue }
                result.append(ChatMessage(role: .assistant, text: text))
            }
        }
        return result
    }

    private func settleInterrupted(_ id: UUID) {
        update(id) { message in
            let trimmed = AskAIMarkdown.trimIncompleteTrailingMarkup(message.text)
            if trimmed.isEmpty {
                message.status = .failed(Self.unreachableMessage)
            } else {
                message.text = trimmed
                message.reasoning = AskAIMarkdown.trimIncompleteTrailingMarkup(message.reasoning)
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

    private func currentReasoning(for id: UUID) -> String {
        messages.first(where: { $0.id == id })?.reasoning ?? ""
    }

    private func isStreaming(_ id: UUID) -> Bool {
        messages.first(where: { $0.id == id })?.status == .streaming
    }

    private static var unreachableMessage: String {
        String(localized: "I couldn't reach the AI service. Check your connection and send again.")
    }

    #if DEBUG
    func loadSnapshot(messages: [AskAIMessage], expandedReasoningIDs: Set<UUID> = []) {
        self.messages = messages
        self.expandedReasoningIDs = expandedReasoningIDs
        self.collapsedReasoningIDs = []
    }
    #endif
}

/// Lightweight "Ask AI" panel for the sentence selected in the reader.
struct AskAISheet: View {
    @State private var viewModel: AskAIViewModel
    @State private var input = ""
    @State private var detent: PresentationDetent = .medium
    @State private var contextExpanded = false
    @State private var pendingAction: PendingAction?
    @State private var runID = 0
    @State private var isFollowingBottom = true
    @State private var userIsScrolling = false
    @State private var stopFeedback = 0
    @FocusState private var inputFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if DEBUG
    private let snapshot: AskAISnapshot.Config?
    #endif

    init(request: AskAIRequest, book: Book?, service: any ChatService) {
        #if DEBUG
        let snapshot = AskAISnapshot.config(for: request)
        self.snapshot = snapshot
        let model = AskAIViewModel(
            selectedText: snapshot?.passage ?? request.text,
            book: book,
            service: snapshot?.snapshotService ?? service
        )
        if let snapshot {
            model.loadSnapshot(
                messages: snapshot.seedMessages,
                expandedReasoningIDs: snapshot.expandedReasoningIDs
            )
        }
        _viewModel = State(initialValue: model)
        _input = State(initialValue: snapshot?.prefill ?? "")
        _detent = State(initialValue: snapshot?.preferredDetent ?? .medium)
        _contextExpanded = State(initialValue: snapshot?.expandContext ?? false)
        #else
        _viewModel = State(initialValue: AskAIViewModel(
            selectedText: request.text,
            book: book,
            service: service
        ))
        #endif
    }

    private enum PendingAction: Equatable {
        case send(String)
        case regenerate(UUID)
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
        .sensoryFeedback(.impact(weight: .light), trigger: viewModel.messages.count)
        .task(id: TaskKey(action: pendingAction, run: runID)) {
            switch pendingAction {
            case .send(let question):
                await viewModel.send(question)
            case .regenerate(let messageID):
                await viewModel.regenerate(messageID)
            case nil:
                break
            }
        }
        #if DEBUG
        .task {
            guard let snapshot else { return }
            await AskAISnapshot.automate(
                snapshot,
                viewModel: viewModel,
                focusInput: { inputFocused = true },
                clearInput: { input = "" },
                sendQuickPrompt: { start(.send(quickPrompts[0])) },
                submitInput: { submit() }
            )
        }
        #endif
    }

    // MARK: - Context

    /// The selected sentence is pinned above the conversation and stays in the model context.
    /// 默认最多两行；长段落可点开看全文，避免固定区吃掉对话空间。
    private var contextCanExpand: Bool {
        let weighted = viewModel.selectedText.unicodeScalars.reduce(0) { total, scalar in
            total + (scalar.value >= 0x2E80 ? 2 : 1)
        }
        return weighted > (dynamicTypeSize.isAccessibilitySize ? 30 : 76)
    }

    private var contextCardContent: some View {
        VStack(alignment: .leading, spacing: Spacing.halfStep) {
            HStack(spacing: Spacing.xs) {
                Text("Selected text")
                    .tText(.meta)
                Spacer(minLength: 0)
                if contextCanExpand {
                    Image(systemName: contextExpanded ? "chevron.up" : "chevron.down")
                        .tIcon(IconRole.badge, weight: .semibold)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
            }
            Text(viewModel.selectedText)
                .tText(.body)
                .lineLimit(contextExpanded ? nil : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(Theme.fill)
        )
    }

    @ViewBuilder
    private var contextCard: some View {
        Group {
            if contextCanExpand {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        contextExpanded.toggle()
                    }
                } label: {
                    contextCardContent
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(Text(contextExpanded
                    ? LocalizedStringKey("Collapse selected text")
                    : LocalizedStringKey("Expand selected text")))
                .accessibilityValue(contextExpanded ? Text("Expanded") : Text("Collapsed"))
            } else {
                contextCardContent
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.top, Spacing.xs)
        .padding(.bottom, Spacing.halfStep)
    }

    // MARK: - Conversation

    private var latestAssistantID: UUID? {
        viewModel.messages.last(where: { $0.role == .assistant })?.id
    }

    private var showsScrollToLatest: Bool {
        !viewModel.messages.isEmpty && !isFollowingBottom
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            GeometryReader { viewport in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.md) {
                        if viewModel.messages.isEmpty {
                            promptList
                        } else {
                            ForEach(viewModel.messages) { message in
                                AskAIMessageRow(
                                    message: message,
                                    isReasoningExpanded: viewModel.isReasoningExpanded(message.id),
                                    isLatestAssistant: message.id == latestAssistantID,
                                    onToggleReasoning: {
                                        withAnimation(.easeOut(duration: 0.15)) {
                                            viewModel.toggleReasoning(message.id)
                                        }
                                    },
                                    onRegenerate: { start(.regenerate(message.id)) }
                                )
                                .id(message.id)
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.sm)
                    // 空态把推荐问题贴近输入栏（拇指可达），大档下不再悬在顶部留出大片空茫。
                    .frame(
                        minHeight: viewModel.messages.isEmpty ? viewport.size.height : nil,
                        alignment: .bottom
                    )
                }
                .overlay(alignment: .bottomTrailing) {
                    if showsScrollToLatest {
                        scrollToLatestButton(proxy)
                            .padding(.trailing, Spacing.sm)
                            .padding(.bottom, Spacing.sm)
                            .transition(.opacity.combined(with: .scale))
                    }
                }
                .animation(.easeOut(duration: 0.15), value: showsScrollToLatest)
                .scrollDismissesKeyboard(.interactively)
                .onTapGesture { inputFocused = false }
                .onChange(of: viewModel.messages) { old, new in
                    guard isFollowingBottom else { return }
                    scrollToBottom(proxy, animated: new.count != old.count)
                }
                .onChange(of: inputFocused) { _, focused in
                    guard focused else { return }
                    if detent != .large { detent = .large }
                    guard isFollowingBottom else { return }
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
                #if DEBUG
                .task(id: snapshot?.scrollToLatestOnAppear) {
                    guard snapshot?.scrollToLatestOnAppear == true else { return }
                    try? await Task.sleep(for: .milliseconds(900))
                    guard let firstID = viewModel.messages.first?.id else { return }
                    proxy.scrollTo(firstID, anchor: .top)
                    isFollowingBottom = false
                }
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scrollToLatestButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            isFollowingBottom = true
            scrollToBottom(proxy, animated: true)
        } label: {
            Image(systemName: "arrow.down")
                .tIcon(IconRole.control, weight: .semibold)
                .foregroundStyle(Theme.accent)
                .frame(
                    width: ReadingStats.minimumHitTarget,
                    height: ReadingStats.minimumHitTarget
                )
                .background(Circle().fill(Theme.card))
                .overlay(Circle().strokeBorder(Theme.separator, lineWidth: 1))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Scroll to latest")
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
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Suggested Questions")
                .tText(.meta)
            ForEach(quickPrompts, id: \.self) { prompt in
                Button {
                    start(.send(prompt))
                } label: {
                    HStack(alignment: .center, spacing: Spacing.xs) {
                        Text(prompt)
                            .tText(.body)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up")
                            .tIcon(IconRole.badge, weight: .semibold)
                            .foregroundStyle(Theme.accent)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xs)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: ReadingStats.minimumHitTarget,
                        alignment: .leading
                    )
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
                TextField(
                    "Ask a question about this passage…",
                    text: $input,
                    prompt: Text("Ask a question about this passage…")
                        .foregroundStyle(Theme.inkSecondary),
                    axis: .vertical
                )
                .font(.app(.body))
                .lineLimit(1...5)
                .focused($inputFocused)
                .foregroundStyle(Theme.ink)
                .padding(.leading, Spacing.sm)
                .padding(.trailing, showsInputButton ? 0 : Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .frame(minHeight: ReadingStats.minimumHitTarget)
                .submitLabel(.send)
                .onSubmit { submit() }

                if viewModel.isAnswering {
                    TIconButton(systemName: "stop.fill") {
                        stopFeedback += 1
                        viewModel.stop()
                    }
                    .accessibilityLabel("Stop generating")
                    .padding(.trailing, Spacing.halfStep)
                } else if canSend {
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
        .sensoryFeedback(.impact(weight: .light), trigger: stopFeedback)
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !viewModel.isAnswering
    }

    private var showsInputButton: Bool {
        canSend || viewModel.isAnswering
    }

    private func submit() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !viewModel.isAnswering else { return }
        input = ""
        start(.send(question))
    }

    private func start(_ action: PendingAction) {
        guard !viewModel.isAnswering else { return }
        if detent != .large { detent = .large }
        isFollowingBottom = true
        pendingAction = action
        runID += 1
    }
}

private struct AskAIMessageRow: View {
    let message: AskAIMessage
    let isReasoningExpanded: Bool
    let isLatestAssistant: Bool
    let onToggleReasoning: () -> Void
    let onRegenerate: () -> Void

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

    private var isSettled: Bool {
        message.status == .done || message.status == .stopped
    }

    private var isThinkingOnly: Bool {
        message.status == .streaming && message.text.isEmpty && !message.reasoning.isEmpty
    }

    private var showsActionRow: Bool {
        if isThinkingOnly { return false }
        switch message.status {
        case .done, .stopped:
            return !message.text.isEmpty || isLatestAssistant || !message.reasoning.isEmpty
        case .streaming:
            return false
        case .failed:
            return !message.reasoning.isEmpty
        }
    }

    private var assistantContent: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if !message.text.isEmpty {
                AskAIMarkdownView(markdown: message.text)
                    .equatable()
            }
            if isThinkingOnly {
                thinkingPanel
            }
            statusContent
            if showsActionRow {
                actionRow
            }
            if !message.reasoning.isEmpty, !isThinkingOnly, isReasoningExpanded {
                reasoningBox
            }
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        switch message.status {
        case .streaming:
            if !message.text.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.accent)
            } else if message.reasoning.isEmpty {
                HStack(spacing: Spacing.xs) {
                    ProgressView()
                        .tint(Theme.accent)
                    Text("Thinking…")
                        .tText(.hint)
                }
            }
        case .done:
            EmptyView()
        case .stopped:
            Text("Response stopped.")
                .tText(.hint)
        case .failed(let errorMessage):
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(errorMessage)
                    .tText(.secondary)
                if isLatestAssistant {
                    TButton("Retry", style: .secondary) {
                        onRegenerate()
                    }
                }
            }
        }
    }

    /// 思考阶段把推理过程直接摊开，让用户看得见进展；正文开始后由 ViewModel 自动收起。
    private var thinkingPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button(action: onToggleReasoning) {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "chevron.right")
                        .tIcon(IconRole.badge, weight: .semibold)
                        .foregroundStyle(Theme.inkSecondary)
                        .rotationEffect(.degrees(isReasoningExpanded ? 90 : 0))
                    Text("Thinking…")
                        .tText(.meta)
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Theme.accent)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: ReadingStats.minimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(Text("Thinking process"))
            .accessibilityValue(isReasoningExpanded ? Text("Expanded") : Text("Collapsed"))

            if isReasoningExpanded {
                reasoningBox
            }
        }
    }

    private var reasoningBox: some View {
        AskAIMarkdownView(markdown: message.reasoning, textColor: Theme.inkSecondary)
            .equatable()
            .padding(Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Theme.fill)
            )
    }

    private var actionRow: some View {
        HStack(spacing: Spacing.xs) {
            if !message.text.isEmpty, isSettled {
                AskAICopyButton(text: message.text, title: "Copy", icon: "doc.on.doc")
            }
            if isLatestAssistant, isSettled {
                Button(action: onRegenerate) {
                    Image(systemName: "arrow.clockwise")
                        .tIcon(IconRole.control, weight: .semibold)
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(
                            width: ReadingStats.minimumHitTarget,
                            height: ReadingStats.minimumHitTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Regenerate")
            }
            Spacer(minLength: 0)
            if !message.reasoning.isEmpty, !isThinkingOnly {
                Button(action: onToggleReasoning) {
                    HStack(spacing: Spacing.halfStep) {
                        Text("Thinking process")
                            .tText(.meta, color: Theme.inkSecondary)
                        Image(systemName: "chevron.right")
                            .tIcon(IconRole.badge, weight: .semibold)
                            .foregroundStyle(Theme.inkSecondary)
                            .rotationEffect(.degrees(isReasoningExpanded ? 90 : 0))
                    }
                    .frame(minHeight: ReadingStats.minimumHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Thinking process")
                .accessibilityValue(isReasoningExpanded ? Text("Expanded") : Text("Collapsed"))
            }
        }
    }
}
