import SwiftData
import SwiftUI

/// 笔记页：把阅读时的高亮（`Highlight`）与读后感（`Reflection`）按书聚合。
/// 这是「笔记沉淀」在现有数据上的只读入口，写读后感仍走 `ReflectionSheet`。
struct NoteView: View {
    @Query private var books: [Book]
    @Query(sort: \Highlight.createdAt, order: .reverse) private var highlights: [Highlight]
    @Query(sort: \Reflection.date, order: .reverse) private var reflections: [Reflection]

    @State private var showsReflectionSheet = false

    var body: some View {
        NavigationStack {
            Group {
                if groups.isEmpty {
                    emptyState
                } else {
                    noteList
                }
            }
            .background(Theme.groupedCanvas)
            .navigationTitle("Note")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsReflectionSheet = true
                    } label: {
                        Image(systemName: "square.and.pencil").tIcon(IconRole.control)
                    }
                    .accessibilityLabel("Write a Reflection")
                    .disabled(books.isEmpty)
                }
            }
            .sheet(isPresented: $showsReflectionSheet) {
                ReflectionSheet(books: books)
            }
        }
    }

    // MARK: - 列表

    private var noteList: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.entries) { entry in
                        entryRow(entry)
                    }
                } header: {
                    Text(group.title).textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func entryRow(_ entry: NoteEntry) -> some View {
        switch entry {
        case .highlight(let highlight):
            highlightRow(highlight)
        case .reflection(let reflection):
            reflectionRow(reflection)
        }
    }

    private func highlightRow(_ highlight: Highlight) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(highlight.text)
                .tText(.quote)
                .padding(.leading, Spacing.sm)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color(highlight.color.uiColor))
                        .frame(width: Spacing.halfStep)
                }

            if let note = highlight.note?.trimmingCharacters(in: .whitespacesAndNewlines),
               !note.isEmpty {
                Text(note)
                    .tText(.secondary)
            }

            Text(highlight.createdAt.formatted(date: .abbreviated, time: .omitted))
                .tText(.meta)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.halfStep)
        .accessibilityElement(children: .combine)
    }

    private func reflectionRow(_ reflection: Reflection) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let rating = reflection.rating {
                RatingStars(value: rating)
            }
            let note = reflection.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !note.isEmpty {
                Text(note)
                    .tText(.body)
            }
            Text(reflection.date.formatted(date: .abbreviated, time: .omitted))
                .tText(.meta)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.halfStep)
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        TEmptyState(
            illustration: "EmptyStateReading",
            title: "No Notes Yet",
            message: "Highlight lines while reading or write a reflection — your notes will collect here."
        ) {
            if !books.isEmpty {
                TButton("Write a Reflection", style: .primary) {
                    showsReflectionSheet = true
                }
            }
        }
    }

    // MARK: - 聚合

    private enum NoteEntry: Identifiable {
        case highlight(Highlight)
        case reflection(Reflection)

        var id: UUID {
            switch self {
            case .highlight(let highlight): return highlight.id
            case .reflection(let reflection): return reflection.id
            }
        }

        var date: Date {
            switch self {
            case .highlight(let highlight): return highlight.createdAt
            case .reflection(let reflection): return reflection.date
            }
        }
    }

    private struct NoteGroup: Identifiable {
        let id: UUID
        let title: String
        let entries: [NoteEntry]
        let latest: Date
    }

    private var groups: [NoteGroup] {
        var entriesByBook: [UUID: [NoteEntry]] = [:]
        for highlight in highlights {
            entriesByBook[highlight.bookID, default: []].append(.highlight(highlight))
        }
        for reflection in reflections {
            entriesByBook[reflection.bookID, default: []].append(.reflection(reflection))
        }

        let titles = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0.title) })
        let reflectionTitles = Dictionary(
            reflections.map { ($0.bookID, $0.bookTitle) },
            uniquingKeysWith: { first, _ in first }
        )

        return entriesByBook.map { bookID, entries in
            let sorted = entries.sorted { $0.date > $1.date }
            return NoteGroup(
                id: bookID,
                title: titles[bookID] ?? reflectionTitles[bookID] ?? String(localized: "Unknown Book"),
                entries: sorted,
                latest: sorted.first?.date ?? .distantPast
            )
        }
        .sorted { $0.latest > $1.latest }
    }
}
