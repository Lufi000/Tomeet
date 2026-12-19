import SwiftUI
import SwiftData

/// 笔记页：把高亮与想法按书聚在一起，可从路径页或单条路径进入。
struct NotesView: View {
    let path: PathDefinition?

    @Environment(\.modelContext) private var context
    @Query private var books: [Book]
    @Query private var highlights: [Highlight]
    @Query private var reflections: [Reflection]
    @State private var groups: [NoteBookGroup] = []
    @State private var loadFailed = false
    @State private var showsLoadAlert = false
    @State private var showsImport = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                TPageHeader(
                    path.map { "Notes · \($0.title)" } ?? "Notes",
                    subtitle: "Your own words, grouped by book."
                )

                if loadFailed {
                    TEmptyState(
                        illustration: "EmptyStateReading",
                        title: "Couldn't load notes",
                        message: "Try again in a moment."
                    )
                } else if groups.isEmpty {
                    TEmptyState(
                        illustration: "EmptyStateReading",
                        title: "No notes yet",
                        message: "Highlight a passage while reading, or write a reflection in Journal."
                    )
                } else {
                    ForEach(groups) { group in
                        bookSection(group)
                    }
                }
            }
            .padding(.vertical, Spacing.sm)
        }
        .background(Theme.canvas)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't load notes", isPresented: $showsLoadAlert) {
            Button("OK", role: .cancel) {}
        }
        .task { load() }
        .onChange(of: books.count) { load() }
        .onChange(of: highlights.count) { load() }
        .onChange(of: reflections.count) { load() }
        .toolbar {
            Button("Import from WeChat") { showsImport = true }
        }
        .sheet(isPresented: $showsImport) {
            WeChatImportView(path: path) { load() }
        }
    }

    // MARK: - 内容

    private func bookSection(_ group: NoteBookGroup) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(group.bookTitle)
                .tText(.sectionTitle)

            ForEach(group.entries) { entry in
                noteRow(entry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .padding(.horizontal, Spacing.md)
    }

    private func noteRow(_ entry: NoteEntry) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Text(entry.source.displayName)
                    .tText(.meta)
                Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                    .tText(.meta)
            }

            if let quote = entry.quote {
                Text("“\(quote)”")
                    .tText(.body)
            }

            if let thought = entry.thought {
                Text(thought)
                    .tText(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 数据

    private func load() {
        do {
            let paths: [PathDefinition]
            if let path {
                paths = [path]
            } else {
                paths = (try? PathCatalogLoader.load().directions.flatMap(\.paths)) ?? []
            }
            let notes = try ReadingRepository(context: context).notes()
            let resolved = NoteAggregator.resolvingPathKeys(notes, paths: paths, books: books)
            let filtered = path.map { NoteAggregator.filter(resolved, for: $0, books: books) } ?? resolved
            groups = NoteAggregator.groupedByBook(filtered)
            loadFailed = false
        } catch {
            groups = []
            loadFailed = true
            showsLoadAlert = true
        }
    }
}
