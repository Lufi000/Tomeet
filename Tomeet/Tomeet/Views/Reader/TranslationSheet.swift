import Observation
import SwiftUI

/// One requested translation of selected reader text.
struct TranslationRequest: Identifiable {
    let id = UUID()
    let text: String
}

@MainActor
@Observable
final class TranslationViewModel {
    let selectedText: String
    let sourceLanguage: DetectedLanguage?
    private(set) var targetLanguage: TranslationLanguage?
    private(set) var translatedText = ""
    private(set) var isTranslating = false
    private(set) var errorMessage: String?

    private let service: any ChatService
    private let defaults: UserDefaults
    private var requestToken = 0

    init(selectedText: String, service: any ChatService, defaults: UserDefaults = .standard) {
        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.selectedText = trimmed
        self.sourceLanguage = DetectedLanguage.detect(in: trimmed)
        self.targetLanguage = TranslationPreferences.targetLanguage(in: defaults)
        self.service = service
        self.defaults = defaults
    }

    var needsTargetSelection: Bool { targetLanguage == nil }

    func selectTarget(_ language: TranslationLanguage) {
        guard language != targetLanguage else { return }
        TranslationPreferences.setTargetLanguage(language, in: defaults)
        requestToken += 1
        targetLanguage = language
        translatedText = ""
        errorMessage = nil
    }

    func translate() async {
        guard let target = targetLanguage, !selectedText.isEmpty else { return }
        requestToken += 1
        let token = requestToken
        translatedText = ""
        errorMessage = nil
        isTranslating = true

        let prompt = TranslationPrompt.make(
            selectedText: selectedText,
            source: sourceLanguage,
            target: target
        )
        let stream = service.replyStream(
            to: [ChatMessage(role: .user, text: prompt)],
            contextBook: nil
        )
        do {
            for try await chunk in stream {
                guard !Task.isCancelled, token == requestToken else { return }
                translatedText += chunk
            }
            guard !Task.isCancelled, token == requestToken else { return }
            translatedText = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
            isTranslating = false
            if translatedText.isEmpty {
                errorMessage = String(localized: "Translation failed. Check your connection and try again.")
            }
        } catch is CancellationError {
            // A new target or a dismissed sheet takes over; the next task owns the state.
        } catch {
            guard token == requestToken else { return }
            isTranslating = false
            if let chatError = error as? ChatServiceError {
                errorMessage = chatError.localizedDescription
            } else {
                errorMessage = String(localized: "Translation failed. Check your connection and try again.")
            }
        }
    }
}

/// Translation panel: picks the target language once, remembers it, and translates only the selection.
struct TranslationSheet: View {
    @State private var viewModel: TranslationViewModel
    @State private var retryCount = 0
    @Environment(\.dismiss) private var dismiss

    init(request: TranslationRequest, service: any ChatService, defaults: UserDefaults = .standard) {
        _viewModel = State(initialValue: TranslationViewModel(
            selectedText: request.text,
            service: service,
            defaults: defaults
        ))
    }

    private struct TaskKey: Equatable {
        let target: TranslationLanguage?
        let retry: Int
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.needsTargetSelection {
                    targetPicker
                } else {
                    resultView
                }
            }
            .navigationTitle("Translate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - First-time target language

    private var targetPicker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                if let source = viewModel.sourceLanguage {
                    Text("Detected: \(source.displayName)")
                        .tText(.secondary)
                }
                Text("Choose target language")
                    .tText(.cellTitle)
                VStack(spacing: Spacing.xs) {
                    ForEach(TranslationLanguage.allCases) { language in
                        Button {
                            viewModel.selectTarget(language)
                        } label: {
                            HStack(spacing: Spacing.xs) {
                                Text(language.displayName)
                                    .tText(.body)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .tIcon(IconRole.badge, weight: .semibold)
                                    .foregroundStyle(Theme.inkTertiary)
                            }
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, Spacing.xs)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                    .fill(Theme.fill)
                            )
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel(language.displayName)
                    }
                }
                Text("You can change this later.")
                    .tText(.hint)
            }
            .padding(Spacing.md)
        }
        .background(Theme.canvas)
    }

    // MARK: - Translation result

    private var resultView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                languageBar
                selectedTextSection
                translationSection
            }
            .padding(Spacing.md)
        }
        .background(Theme.canvas)
        .task(id: TaskKey(target: viewModel.targetLanguage, retry: retryCount)) {
            await viewModel.translate()
        }
    }

    private var languageBar: some View {
        HStack(spacing: Spacing.xs) {
            if let source = viewModel.sourceLanguage {
                Text(source.displayName)
                    .tText(.meta)
                Image(systemName: "arrow.right")
                    .tIcon(IconRole.badge, weight: .semibold)
                    .foregroundStyle(Theme.inkTertiary)
                    .accessibilityHidden(true)
            }
            if let target = viewModel.targetLanguage {
                Menu {
                    ForEach(TranslationLanguage.allCases) { language in
                        Button {
                            viewModel.selectTarget(language)
                        } label: {
                            if language == target {
                                Label(language.displayName, systemImage: "checkmark")
                            } else {
                                Text(language.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: Spacing.halfStep) {
                        Text(target.displayName)
                            .tText(.button, color: Theme.accent)
                        Image(systemName: "chevron.down")
                            .tIcon(IconRole.badge, weight: .semibold)
                            .foregroundStyle(Theme.accent)
                    }
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, Spacing.halfStep)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .fill(Theme.accentSoft)
                    )
                }
                .accessibilityLabel("Target language")
            }
            Spacer(minLength: 0)
        }
    }

    private var selectedTextSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Selected text")
                .tText(.meta)
            Text(viewModel.selectedText)
                .tText(.body)
                .padding(Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .fill(Theme.fill)
                )
        }
    }

    private var translationSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Translation")
                .tText(.meta)
            Group {
                if viewModel.isTranslating && viewModel.translatedText.isEmpty {
                    HStack(spacing: Spacing.xs) {
                        ProgressView()
                            .tint(Theme.accent)
                        Text("Translating…")
                            .tText(.secondary)
                    }
                } else if let message = viewModel.errorMessage {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text(message)
                            .tText(.secondary)
                        TButton("Retry", style: .primary) {
                            retryCount += 1
                        }
                    }
                } else {
                    Text(viewModel.translatedText)
                        .tText(.body)
                        .textSelection(.enabled)
                }
            }
            .padding(Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(Theme.fill)
            )
        }
    }
}
