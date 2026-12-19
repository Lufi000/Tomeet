import SwiftUI
import SwiftData

/// 对话区（消息流 + 输入条），绑定单本书。
struct BookChatView: View {
    let book: Book

    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: AIChatViewModel
    @State private var input = ""
    /// 建议问题在 init 算一次，避免每次 body 重算都重读磁盘 JSON。
    @State private var suggestedPrompts: [String]
    @FocusState private var inputFocused: Bool

    init(book: Book) {
        self.book = book
        _viewModel = State(wrappedValue: AIChatViewModel(selectedBook: book))
        _suggestedPrompts = State(wrappedValue: SuggestedPrompts.prompts(for: book))
    }

    var body: some View {
        VStack(spacing: 0) {
            messageList
            if !viewModel.messages.isEmpty {
                Text("AI can be wrong. Check important details against the book.")
                    .tText(.hint)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Spacing.md)
                    .padding(.bottom, Spacing.xs)
            }
            inputBar
        }
        .background(Theme.canvas)
        .task {
            viewModel.chatService = ProviderChatService.resolve(
                context: modelContext,
                book: book
            )
        }
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if viewModel.messages.isEmpty {
                    promptList
                } else {
                    LazyVStack(spacing: Spacing.sm) {
                        ForEach(viewModel.messages) { message in
                            MessageBubble(message: message)
                                .id(message.id)
                        }
                    }
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.sm)
                }
            }
            .onChange(of: viewModel.messages.last?.text) { _, _ in
                if let lastID = viewModel.messages.last?.id {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture { inputFocused = false }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 空态：预设问题做成可点的卡片。
    private var promptList: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Suggested Questions")
                .tText(.meta)
                .padding(.horizontal, Spacing.xs)

            ForEach(suggestedPrompts, id: \.self) { prompt in
                Button {
                    Task { await viewModel.send(prompt) }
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
                    .tCard(radius: Radius.lg)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.top, Spacing.lg)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Input

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: Spacing.xs) {
            TextField("Ask about this book…", text: $input, axis: .vertical)
                .font(.app(.body))
                .lineLimit(1...4)
                .focused($inputFocused)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .background(
                    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                        .fill(Theme.fill)
                )
                .onSubmit { send() }

            TIconButton(systemName: "arrow.up", isEnabled: canSend, action: send)
                .accessibilityLabel("Send message")
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !viewModel.isResponding
    }

    private func send() {
        let text = input
        // 持焦的 TextField 会忽略外部对 binding 的写入，先失焦再清空，随后恢复焦点。
        inputFocused = false
        input = ""
        Task { @MainActor in inputFocused = true }
        Task { await viewModel.send(text) }
    }
}

private struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: Spacing.xl) }
            if isThinking {
                Text("Thinking…")
                    .tText(.hint)
            } else if message.role == .user {
                Text(message.text)
                    .tText(.body, color: Theme.onAccent)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xs)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                            .fill(Theme.accentFill)
                    )
            } else {
                // AI 回复纯文本，无气泡
                content
                    .font(.app(.body))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if message.role == .assistant && !isThinking { Spacer(minLength: Spacing.xl) }
        }
    }

    private var isThinking: Bool {
        message.role == .assistant && message.text.isEmpty
    }

    /// AI 回复按 Markdown 渲染（斜体/粗体/列表），解析失败回退纯文本。
    private var content: Text {
        if let attributed = try? AttributedString(markdown: message.text) {
            return Text(attributed)
        }
        return Text(message.text)
    }
}
