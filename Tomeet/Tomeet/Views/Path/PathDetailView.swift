import SwiftUI
import SwiftData

/// 路径详情：进度、加入按钮，以及按周解锁的书目列表。
struct PathDetailView: View {
    let path: PathDefinition
    let enrollment: PathEnrollment?

    @Environment(\.modelContext) private var context
    @State private var currentEnrollment: PathEnrollment?
    @State private var joinFailed = false

    /// 首帧就带上已有 enrollment，避免已加入的路径先闪一下「Join this path」。
    init(path: PathDefinition, enrollment: PathEnrollment?) {
        self.path = path
        self.enrollment = enrollment
        _currentEnrollment = State(initialValue: enrollment)
    }

    private var schedule: PathSchedule {
        PathSchedule(bookCount: path.books.count, joinedAt: currentEnrollment?.joinedAt ?? .now)
    }

    private var completedBookCount: Int {
        let pathKeys = Set(path.books.map(\.key))
        return pathKeys.intersection(currentEnrollment?.completedBookKeys ?? []).count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                TPageHeader(path.title, subtitle: path.promise)

                if currentEnrollment != nil {
                    progress
                } else {
                    joinButton
                }

                NavigationLink("Notes from this path") {
                    NotesView(path: path)
                }
                .tText(.button)
                .padding(.horizontal, Spacing.md)

                bookList
            }
            .padding(.vertical, Spacing.sm)
        }
        .background(Theme.canvas)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't join this path", isPresented: $joinFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again in a moment.")
        }
        .task {
            if currentEnrollment == nil, let enrollment {
                currentEnrollment = enrollment
            }
        }
    }

    // MARK: - 进度

    private var progress: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Week \(schedule.currentWeek(now: .now)) of \(path.books.count)")
                .tText(.sectionTitle)
            Text("\(completedBookCount) of \(path.books.count) read")
                .tText(.meta)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .padding(.horizontal, Spacing.md)
    }

    private var joinButton: some View {
        TButton("Join this path", style: .primary) { join() }
            .padding(.horizontal, Spacing.md)
    }

    private func join() {
        do {
            currentEnrollment = try PathRepository(context: context).enroll(path: path)
        } catch {
            joinFailed = true
        }
    }

    // MARK: - 书目

    private var bookList: some View {
        VStack(spacing: Spacing.sm) {
            ForEach(Array(path.books.enumerated()), id: \.element.id) { index, book in
                NavigationLink {
                    PathBookDetailView(path: path, pathBook: book, enrollment: currentEnrollment)
                } label: {
                    bookRow(book, index: index)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private func bookRow(_ book: PathBookDefinition, index: Int) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Text("\(index + 1)")
                .tText(.meta)
                .monospacedDigit()

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(book.title)
                    .tText(.sectionTitle)
                Text(book.author)
                    .tText(.secondary)
                Text(book.role.displayName)
                    .tText(.meta)

                if let lockText = lockText(forBookAt: index) {
                    Text(lockText)
                        .tText(.meta, color: Theme.accent)
                }
            }

            Spacer()

            if currentEnrollment?.completedBookKeys.contains(book.key) == true {
                Image(systemName: "checkmark.circle.fill")
                    .tIcon(IconRole.badge)
                    .foregroundStyle(Theme.accent)
                    .accessibilityLabel("Read")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
    }

    /// 日期只到天：`unlockDate` 带着加入时刻，而解锁门按自然日比较，两者最多差一天。
    private func lockText(forBookAt index: Int) -> String? {
        guard currentEnrollment != nil else { return "Join to unlock" }
        guard !schedule.isUnlocked(bookAt: index, now: .now) else { return nil }
        let date = schedule.unlockDate(forBookAt: index)
        return "Unlocks \(date.formatted(date: .abbreviated, time: .omitted))"
    }
}
