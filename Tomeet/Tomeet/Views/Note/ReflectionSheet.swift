import SwiftData
import SwiftUI

/// 写读后感的表单。选书、评分（可空）、一段话；存储在本机。
struct ReflectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    let books: [Book]
    var onSaved: (() -> Void)? = nil

    @State private var selectedBookID: UUID?
    @State private var rating = 0
    @State private var note = ""
    @State private var saveFailed = false

    private var canSave: Bool {
        selectedBookID != nil
            && (rating > 0 || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Book") {
                    Picker("Book", selection: $selectedBookID) {
                        Text("Choose a book").tag(UUID?.none)
                        ForEach(books) { book in
                            Text(book.title).tag(Optional(book.id))
                        }
                    }
                }

                Section("Rating") {
                    VStack(spacing: Spacing.xs) {
                        HStack {
                            Spacer()
                            EditableRating(value: $rating)
                            Spacer()
                        }
                        Text(rating == 0 ? "Not rated" : "\(rating) of 5")
                            .tText(.meta)
                    }
                }

                Section("Note") {
                    TextEditor(text: $note)
                        .frame(minHeight: Spacing.hero * 2)
                        .overlay(alignment: .topLeading) {
                            if note.isEmpty {
                                Text("What stayed with you?")
                                    .tText(.hint)
                                    .allowsHitTesting(false)
                                    .padding(.top, Spacing.xs)
                                    .padding(.leading, Spacing.halfStep)
                            }
                        }
                }

                Section {
                    Text("Ratings and notes stay on this device.")
                        .tText(.hint)
                }
            }
            .navigationTitle("Reflection")
            .navigationBarTitleDisplayMode(.inline)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
            .onAppear {
                if selectedBookID == nil { selectedBookID = books.first?.id }
            }
            .alert("Couldn't Save", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your reflection wasn't saved. Please try again.")
            }
        }
    }

    private func save() {
        guard let bookID = selectedBookID,
              let book = books.first(where: { $0.id == bookID }) else { return }
        let draft = ReflectionDraft(
            bookID: book.id,
            bookTitle: book.title,
            rating: rating == 0 ? nil : rating,
            note: note,
            date: .now
        )
        do {
            try ReadingRepository(context: context).saveReflection(draft)
            onSaved?()
            dismiss()
        } catch {
            saveFailed = true
        }
    }
}

/// 只读五星。实心 / 空心字形区分，不靠颜色单独传意。
struct RatingStars: View {
    let value: Int

    var body: some View {
        HStack(spacing: Spacing.halfStep) {
            ForEach(1...5, id: \.self) { star in
                Image(systemName: star <= value ? "star.fill" : "star")
                    .tIcon(IconRole.badge)
                    .foregroundStyle(star <= value ? Theme.accent : Theme.inkTertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) out of 5 stars")
    }
}

private struct EditableRating: View {
    @Binding var value: Int

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(1...5, id: \.self) { star in
                Button {
                    // 再点同一颗星 = 取消评分（可以只写字不打星）。
                    value = value == star ? 0 : star
                } label: {
                    Image(systemName: star <= value ? "star.fill" : "star")
                        .tIcon(IconRole.emphasis)
                        .foregroundStyle(star <= value ? Theme.accent : Theme.inkTertiary)
                        .frame(
                            width: ReadingStats.minimumHitTarget,
                            height: ReadingStats.minimumHitTarget
                        )
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("\(star) star\(star == 1 ? "" : "s")")
                .accessibilityAddTraits(star <= value ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rating")
        .accessibilityValue(value == 0 ? "Not rated" : "\(value) of 5")
    }
}
