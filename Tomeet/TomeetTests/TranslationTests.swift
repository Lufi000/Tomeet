import Foundation
import Testing
import UIKit
@testable import Tomeet

struct TranslationTests {
    private func makeDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "TranslationTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    @Test func detectsSourceLanguageFromSelectedText() throws {
        #expect(DetectedLanguage.detect(in: "The quick brown fox")?.code == "en")
        #expect(DetectedLanguage.detect(in: "阅读")?.code == "zh-Hans")
        #expect(DetectedLanguage.detect(in: "こんにちは")?.code == "ja")
        #expect(DetectedLanguage.detect(in: "안녕하세요")?.code == "ko")
        #expect(DetectedLanguage.detect(in: "   ") == nil)
    }

    @Test func targetLanguageIsPersisted() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(TranslationPreferences.targetLanguage(in: defaults) == nil)
        TranslationPreferences.setTargetLanguage(.japanese, in: defaults)
        #expect(TranslationPreferences.targetLanguage(in: defaults) == .japanese)

        // A fresh defaults handle is what a later launch sees.
        let relaunched = try #require(UserDefaults(suiteName: suite))
        #expect(TranslationPreferences.targetLanguage(in: relaunched) == .japanese)
    }

    @Test func promptTargetsOnlySelectedText() throws {
        let source = try #require(DetectedLanguage.detect(in: "The quick brown fox"))
        let prompt = TranslationPrompt.make(
            selectedText: "brown fox",
            source: source,
            target: .simplifiedChinese
        )
        #expect(prompt.contains("brown fox"))
        #expect(prompt.contains("Simplified Chinese"))
        #expect(prompt.contains("English"))
        #expect(prompt.contains("only"))
    }

    @MainActor
    @Test func viewModelUsesRememberedTargetAndStreamsTranslation() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        TranslationPreferences.setTargetLanguage(.japanese, in: defaults)

        let recorder = MessageRecorder()
        let viewModel = TranslationViewModel(
            selectedText: "  serendipity  ",
            service: StubChatService(reply: "  幸運な偶然  ", recorder: recorder),
            defaults: defaults
        )

        #expect(!viewModel.needsTargetSelection)
        #expect(viewModel.targetLanguage == .japanese)
        #expect(viewModel.selectedText == "serendipity")
        #expect(viewModel.sourceLanguage?.code == "en")

        await viewModel.translate()

        #expect(viewModel.translatedText == "幸運な偶然")
        #expect(!viewModel.isTranslating)
        #expect(viewModel.errorMessage == nil)

        let prompt = try #require(recorder.lastMessages.last?.text)
        #expect(prompt.contains("serendipity"))
        #expect(prompt.contains("Japanese"))
    }

    @MainActor
    @Test func firstTranslationChoosesThenRemembersTarget() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let viewModel = TranslationViewModel(
            selectedText: "阅读",
            service: StubChatService(reply: "read", recorder: MessageRecorder()),
            defaults: defaults
        )
        #expect(viewModel.needsTargetSelection)

        viewModel.selectTarget(.english)
        #expect(TranslationPreferences.targetLanguage(in: defaults) == .english)
        #expect(!viewModel.needsTargetSelection)

        viewModel.selectTarget(.korean)
        #expect(TranslationPreferences.targetLanguage(in: defaults) == .korean)
        #expect(viewModel.targetLanguage == .korean)
    }

    @MainActor
    @Test func selectionMenuOffersTranslateAskAIAndHighlightPalette() throws {
        let page = ReaderHostView.ReaderPageVC(theme: .paper, insets: .zero)
        let textView = UITextView()
        textView.text = "serendipity. Second sentence."
        let selection = NSRange(location: 0, length: 11)
        textView.selectedRange = selection
        let ignored = UIAction(title: "Copy") { _ in }

        let menu = try #require(page.textView(
            textView,
            editMenuForTextIn: selection,
            suggestedActions: [ignored]
        ))

        // 不能在菜单回调里同步改选区：改选区会取消系统本次菜单弹出，必须等选区稳定后再扩句补弹。
        #expect(textView.selectedRange == selection)
        #expect(menu.children.count == 3)
        let translate = try #require(menu.children.first as? UIAction)
        #expect(translate.title == String(localized: "Translate"))

        let askAI = try #require(menu.children.dropFirst().first as? UIAction)
        #expect(askAI.title == String(localized: "Ask AI"))

        let highlight = try #require(menu.children.last as? UIMenu)
        #expect(highlight.title == String(localized: "Highlight"))
        #expect(!highlight.options.contains(.displayInline))
        #expect(highlight.children.count == HighlightColor.allCases.count)

        // 动作载荷按扩展后的整句计算（视觉选区与动作同一段文字）。
        let payload = page.selectionPayload(for: selection, in: textView.text ?? "")
        #expect(payload.trimmed == "serendipity.")
    }

    @MainActor
    @Test func selectionMenuExpandsChineseWordToSentence() throws {
        let page = ReaderHostView.ReaderPageVC(theme: .paper, insets: .zero)
        let textView = UITextView()
        let text = "他走进房间。桌上放着一本书。"
        textView.text = text
        let selection = (text as NSString).range(of: "书")
        textView.selectedRange = selection
        let menu = try #require(page.textView(
            textView,
            editMenuForTextIn: selection,
            suggestedActions: []
        ))
        #expect(menu.children.count == 3)
        #expect(textView.selectedRange == selection)
        let askAI = try #require(menu.children.dropFirst().first as? UIAction)
        #expect(askAI.title == String(localized: "Ask AI"))
        let payload = page.selectionPayload(for: selection, in: textView.text ?? "")
        #expect(payload.trimmed == "桌上放着一本书。")
    }
}

// MARK: - Test doubles

private final class MessageRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [ChatMessage] = []

    func record(_ messages: [ChatMessage]) {
        lock.lock()
        self.messages = messages
        lock.unlock()
    }

    var lastMessages: [ChatMessage] {
        lock.lock()
        defer { lock.unlock() }
        return messages
    }
}

private struct StubChatService: ChatService {
    let reply: String
    let recorder: MessageRecorder

    func replyStream(to messages: [ChatMessage], contextBook: Book?) -> AsyncThrowingStream<String, Error> {
        recorder.record(messages)
        let reply = reply
        return AsyncThrowingStream { continuation in
            continuation.yield(reply)
            continuation.finish()
        }
    }
}
