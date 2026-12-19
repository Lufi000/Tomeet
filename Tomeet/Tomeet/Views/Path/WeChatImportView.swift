import SwiftUI
import SwiftData

/// 从微信读书粘贴笔记，存成一条 `Reflection`。
struct WeChatImportView: View {
    let path: PathDefinition?
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]
    @State private var selectedTargetID: String?
    @State private var text = ""
    @State private var saveFailed = false

    private var targets: [WeChatNoteTarget] {
        WeChatNoteImporter.targets(path: path, books: books)
    }

    private var isSelectionValid: Bool {
        guard let selectedTargetID else { return false }
        return targets.contains { $0.id == selectedTargetID }
    }

    private var canSave: Bool {
        isSelectionValid && WeChatNoteImporter.normalize(text) != nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if targets.isEmpty {
                        TEmptyState(
                            illustration: "EmptyStateReading",
                            title: "No books yet",
                            message: "Join a path or import a book first."
                        )
                    } else {
                        bookPicker
                        noteEditor
                    }
                }
                .padding(Spacing.md)
            }
            .background(Theme.canvas)
            .navigationTitle("Import from WeChat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
            .task { selectedTargetID = targets.first?.id }
            .onChange(of: targets.map(\.id)) { reselectIfNeeded() }
            .alert("Couldn't save", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    // MARK: - 输入

    private var bookPicker: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Book")
                .tText(.sectionTitle)
            Picker("Book", selection: $selectedTargetID) {
                ForEach(targets) { target in
                    Text(target.title).tag(Optional(target.id))
                }
            }
            .pickerStyle(.menu)
        }
    }

    private var noteEditor: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Note")
                .tText(.sectionTitle)
            TextEditor(text: $text)
                .frame(minHeight: Spacing.hero)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Paste the note you copied from WeChat Reading.")
                            .tText(.hint)
                            .allowsHitTesting(false)
                            .padding(.top, Spacing.xs)
                            .padding(.leading, Spacing.halfStep)
                    }
                }
        }
    }

    // MARK: - 保存

    private func reselectIfNeeded() {
        if !isSelectionValid {
            selectedTargetID = targets.first?.id
        }
    }

    private func save() {
        guard let selectedTargetID,
              let target = targets.first(where: { $0.id == selectedTargetID }),
              let normalized = WeChatNoteImporter.normalize(text) else { return }
        do {
            try ReadingRepository(context: context).saveReflection(target.draft(note: normalized, date: .now))
            onSaved()
            dismiss()
        } catch {
            saveFailed = true
        }
    }
}