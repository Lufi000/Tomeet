import SwiftUI
import SwiftData

/// 路径中的单本书指南：读前问题、重点章节、读后检查，以及打开/导入/完成。
struct PathBookDetailView: View {
    let path: PathDefinition
    let pathBook: PathBookDefinition
    let enrollment: PathEnrollment?

    @Environment(\.modelContext) private var context
    @Environment(BookOpening.self) private var bookOpening
    @Query private var books: [Book]

    @State private var showsImport = false
    @State private var bookCountBeforeImport: Int?
    @State private var importDidNotMatch = false
    @State private var saveFailed = false
    @State private var currentEnrollment: PathEnrollment?

    /// 首帧就带上已有 enrollment，避免已加入的路径先闪一下「Join this path」。
    init(path: PathDefinition, pathBook: PathBookDefinition, enrollment: PathEnrollment?) {
        self.path = path
        self.pathBook = pathBook
        self.enrollment = enrollment
        _currentEnrollment = State(initialValue: enrollment)
    }

    private var matchedBook: Book? {
        PathBookMatcher.book(for: pathBook, in: books)
    }

    private var schedule: PathSchedule {
        PathSchedule(
            bookCount: path.books.count,
            joinedAt: currentEnrollment?.joinedAt ?? .now
        )
    }

    private var bookIndex: Int { path.books.firstIndex { $0.key == pathBook.key } ?? 0 }

    private var isUnlocked: Bool {
        currentEnrollment != nil && schedule.isUnlocked(bookAt: bookIndex, now: .now)
    }

    private var isCompleted: Bool {
        currentEnrollment?.completedBookKeys.contains(pathBook.key) == true
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                TPageHeader(pathBook.title, subtitle: pathBook.author)

                Text(pathBook.role.displayName)
                    .tText(.meta, color: Theme.accent)
                    .padding(.horizontal, Spacing.md)

                section("Why this book", text: pathBook.whyNow)
                bullets("Before you read", items: pathBook.preQuestions)
                if !pathBook.keyChapters.isEmpty {
                    section("Key chapters", text: pathBook.keyChapters.joined(separator: " · "))
                }
                bullets("After you read", items: pathBook.postCheck)

                if let bridge = pathBook.bridgeFromPrev {
                    section("From the previous book", text: bridge)
                }
                if let bridge = pathBook.bridgeToNext {
                    section("Next", text: bridge)
                }

                actions
            }
            .padding(.vertical, Spacing.sm)
        }
        .background(Theme.canvas)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't save", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again in a moment.")
        }
        .bookImportPresentation(isPresented: $showsImport)
        .onChange(of: books.count) {
            guard let before = bookCountBeforeImport else { return }
            bookCountBeforeImport = nil
            importDidNotMatch = books.count > before && matchedBook == nil
        }
        .task {
            if currentEnrollment == nil, let enrollment {
                currentEnrollment = enrollment
            }
        }
    }

    // MARK: - 指南

    private func section(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .tText(.sectionTitle)
            Text(text)
                .tText(.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .padding(.horizontal, Spacing.md)
    }

    private func bullets(_ title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .tText(.sectionTitle)
            ForEach(items, id: \.self) { item in
                Text("• \(item)")
                    .tText(.body)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - 行动

    @ViewBuilder
    private var actions: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if let matchedBook {
                TButton("Open in Tomeet", style: .primary) {
                    bookOpening.open(matchedBook, from: nil)
                }
            } else {
                TButton("Import EPUB", style: .secondary) {
                    bookCountBeforeImport = books.count
                    showsImport = true
                }
                if importDidNotMatch {
                    Text("Imported, but it doesn't match this guide's title and author.")
                        .tText(.meta)
                }
            }

            if let currentEnrollment {
                if isUnlocked {
                    if isCompleted {
                        HStack(spacing: Spacing.xs) {
                            Image(systemName: "checkmark.circle.fill")
                                .tIcon(IconRole.badge)
                                .foregroundStyle(Theme.accent)
                            Text("Completed")
                                .tText(.meta)
                        }
                    } else {
                        TButton("Mark as read", style: .secondary) {
                            markRead(in: currentEnrollment)
                        }
                    }
                } else {
                    Text("Unlocks \(schedule.unlockDate(forBookAt: bookIndex).formatted(date: .abbreviated, time: .omitted))")
                        .tText(.meta, color: Theme.accent)
                }
            } else {
                Text("Join this path to track your progress.")
                    .tText(.meta)
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private func markRead(in enrollment: PathEnrollment) {
        do {
            try PathRepository(context: context).markBookCompleted(pathBook.key, in: enrollment)
            currentEnrollment = enrollment
        } catch {
            saveFailed = true
        }
    }
}