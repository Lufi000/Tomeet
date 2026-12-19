import SwiftUI
import SwiftData

/// 手账：今天/本周/本月 + 读完/在读/藏书 六格统计、评分分布、读后感列表。
/// 数据全部来自 ReadingRepository。
struct JournalView: View {
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]

    @State private var statistics = ReadingStatistics.empty
    @State private var reflections: [ReflectionEntry] = []
    @State private var showsReflectionSheet = false
    @State private var loadFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Journal")
                        .tText(.pageTitle)
                        .padding(.horizontal, Spacing.md)

                    statisticsRow
                    ratingSpread
                    reflectionsSection
                }
                .padding(.vertical, Spacing.sm)
            }
            .background(Theme.canvas)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsReflectionSheet = true
                    } label: {
                        Image(systemName: "square.and.pencil").tIcon(IconRole.control)
                    }
                    .tint(Theme.solidInk)
                    .accessibilityLabel("Write a reflection")
                    .disabled(books.isEmpty)
                }
            }
            .sheet(isPresented: $showsReflectionSheet) {
                ReflectionSheet(books: books) { load() }
            }
            .alert("Journal unavailable", isPresented: $loadFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your reading history couldn't be loaded. Try again in a moment.")
            }
            .task { load() }
        }
    }

    // MARK: - Statistics

    private var statisticsRow: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                StatTile(
                    value: durationText(statistics.todaySeconds),
                    label: "Today",
                    spokenValue: "\(statistics.todaySeconds / 60) minutes read today"
                )
                StatTile(
                    value: durationText(weeklySeconds),
                    label: "This week",
                    spokenValue: "\(weeklySeconds / 60) minutes read this week"
                )
                StatTile(
                    value: durationText(monthlySeconds),
                    label: "This month",
                    spokenValue: "\(monthlySeconds / 60) minutes read this month"
                )
            }
            HStack(spacing: Spacing.sm) {
                StatTile(
                    value: "\(statistics.booksFinished)",
                    label: "Finished",
                    spokenValue: "\(statistics.booksFinished) books finished"
                )
                StatTile(
                    value: "\(booksInProgress)",
                    label: "Reading",
                    spokenValue: "\(booksInProgress) books in progress"
                )
                StatTile(
                    value: "\(booksToRead)",
                    label: "Want to read",
                    spokenValue: "\(booksToRead) books still to read"
                )
            }
            HStack(spacing: Spacing.xs) {
                Image(systemName: "flame.fill")
                    .tIcon(IconRole.badge)
                    .foregroundStyle(Theme.accent)
                Text("\(statistics.streakDays) day streak")
                    .tText(.meta)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(statistics.streakDays) day streak")
        }
        .padding(.horizontal, Spacing.md)
    }

    private var weeklySeconds: Int {
        guard let interval = Calendar.current.dateInterval(of: .weekOfYear, for: .now) else { return 0 }
        return statistics.seconds(from: interval.start, to: interval.end)
    }

    private var monthlySeconds: Int {
        guard let interval = Calendar.current.dateInterval(of: .month, for: .now) else { return 0 }
        return statistics.seconds(from: interval.start, to: interval.end)
    }

    private var booksInProgress: Int {
        max(statistics.booksStarted - statistics.booksFinished, 0)
    }

    private var booksToRead: Int {
        max(statistics.booksInLibrary - statistics.booksStarted, 0)
    }

    private var completionText: String {
        guard statistics.booksStarted > 0 else { return "No books started yet." }
        let percent = Int((Double(statistics.booksFinished) / Double(statistics.booksStarted) * 100).rounded())
        return "\(percent)% of started books finished."
    }

    // MARK: - Ratings

    private var ratingSpread: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ratings")
                    .tText(.sectionTitle)
                Spacer()
                Text(completionText)
                    .tText(.meta)
            }
            HStack(spacing: Spacing.md) {
                ForEach([5, 4, 3, 2, 1], id: \.self) { star in
                    VStack(spacing: Spacing.halfStep) {
                        Text("\(ratingCounts[star] ?? 0)")
                            .tText(.cellTitle)
                        HStack(spacing: Spacing.halfStep) {
                            Image(systemName: "star.fill").tIcon(IconRole.badge)
                            Text("\(star)").tText(.meta)
                        }
                        .foregroundStyle(Theme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(ratingCounts[star] ?? 0) books rated \(star) out of 5")
                }
            }
            .padding(Spacing.sm)
            .tCard()
        }
        .padding(.horizontal, Spacing.md)
    }

    private var ratingCounts: [Int: Int] {
        Dictionary(grouping: reflections.compactMap(\.rating), by: { $0 })
            .mapValues(\.count)
    }

    private func durationText(_ seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    // MARK: - Reflections

    private var reflectionsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Reflections")
                .tText(.sectionTitle)

            if reflections.isEmpty {
                emptyReflections
            } else {
                ForEach(Array(reflections.prefix(30))) { entry in
                    ReflectionRow(entry: entry)
                }
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private var emptyReflections: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("No reflections yet.")
                .tText(.body)
            Text("Write down what a book left with you — a line is enough.")
                .tText(.secondary)
            Button("Write a reflection") {
                showsReflectionSheet = true
            }
            .tText(.button, color: Theme.accent)
            .buttonStyle(.plain)
            .frame(minHeight: ReadingMetrics.minimumHitTarget)
            .disabled(books.isEmpty)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
    }

    private func load() {
        do {
            let repository = ReadingRepository(context: context)
            statistics = try repository.statistics(now: .now)
            reflections = try repository.reflections(limit: nil)
        } catch {
            loadFailed = true
        }
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let spokenValue: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(value)
                .tText(.sectionTitle)
            Text(label)
                .tText(.meta)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.sm)
        .tCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenValue)
    }
}

private struct ReflectionRow: View {
    let entry: ReflectionEntry

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.bookTitle)
                    .tText(.cellTitle)
                    .lineLimit(1)
                Spacer()
                Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                    .tText(.meta)
            }
            if let rating = entry.rating {
                RatingStars(value: rating)
                    .accessibilityLabel("Rated \(rating) out of 5")
            }
            if !entry.note.isEmpty {
                Text(entry.note)
                    .tText(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
    }
}

/// 只读五星。颜色之外用实心/空心字形区分，不靠颜色单独传意。
private struct RatingStars: View {
    let value: Int

    var body: some View {
        HStack(spacing: Spacing.halfStep) {
            ForEach(1...5, id: \.self) { star in
                Image(systemName: star <= value ? "star.fill" : "star")
                    .tIcon(IconRole.badge)
                    .foregroundStyle(star <= value ? Theme.accent : Theme.inkFaint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) out of 5 stars")
    }
}

// MARK: - Sheet

private struct ReflectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    let books: [Book]
    let onSaved: () -> Void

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
                        .frame(minHeight: 140)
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
            .alert("Couldn't save", isPresented: $saveFailed) {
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
            onSaved()
            dismiss()
        } catch {
            saveFailed = true
        }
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
                        .foregroundStyle(star <= value ? Theme.accent : Theme.inkFaint)
                        .frame(
                            width: ReadingMetrics.minimumHitTarget,
                            height: ReadingMetrics.minimumHitTarget
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(star) star\(star == 1 ? "" : "s")")
                .accessibilityAddTraits(star <= value ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rating")
        .accessibilityValue(value == 0 ? "Not rated" : "\(value) of 5")
    }
}