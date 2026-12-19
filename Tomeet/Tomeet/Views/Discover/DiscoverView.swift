import SwiftUI
import SwiftData

/// 发现页：按书架、主题和搜索筛选，推荐理由只来自真实命中的字段。
/// 偏好存进 SwiftData（DiscoveryPreferenceRepository），下次打开仍在。
struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @Environment(BookOpening.self) private var bookOpening
    @Query private var books: [Book]

    @State private var preference = DiscoveryPreference.all
    @State private var recommendations: [Recommendation] = []
    @State private var catalog: InitialLibraryCatalog?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    sourcePicker
                    themePicker
                }
                .listRowSeparator(.hidden)

                Section("For You") {
                    if recommendations.isEmpty {
                        emptyResults
                    } else {
                        ForEach(recommendations) { recommendation in
                            if let book = books.first(where: { $0.id == recommendation.bookID }) {
                                recommendationRow(book: book, reason: recommendation.reason)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Discover")
            .searchable(
                text: $preference.query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search title or author"
            )
            .task {
                catalog = try? InitialLibraryLoader.load()
                preference = (try? DiscoveryPreferenceRepository(context: context).load()) ?? .all
                refresh()
            }
            .onChange(of: preference) { _, newValue in
                try? DiscoveryPreferenceRepository(context: context).save(newValue)
                refresh()
            }
            .onChange(of: books.count) { _, _ in refresh() }
        }
    }

    // MARK: - Filters

    private var sourceBinding: Binding<ShelfFilter> {
        Binding(
            get: {
                switch (preference.includePublicDomain, preference.includeUploads) {
                case (true, false): return .publicDomain
                case (false, true): return .uploads
                default: return .all
                }
            },
            set: { filter in
                switch filter {
                case .all:
                    preference.includePublicDomain = true
                    preference.includeUploads = true
                case .publicDomain:
                    preference.includePublicDomain = true
                    preference.includeUploads = false
                case .uploads:
                    preference.includePublicDomain = false
                    preference.includeUploads = true
                }
            }
        )
    }

    private var sourcePicker: some View {
        Picker("Shelf", selection: sourceBinding) {
            ForEach(ShelfFilter.allCases) { filter in
                Text(filter.displayName).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.sm, bottom: Spacing.xs, trailing: Spacing.sm))
    }

    private var themePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(catalog?.themes ?? []) { theme in
                    themeChip(theme)
                }
            }
            .padding(.vertical, Spacing.halfStep)
        }
        .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.sm, bottom: Spacing.xs, trailing: Spacing.sm))
    }

    @ViewBuilder
    private func themeChip(_ theme: InitialTheme) -> some View {
        let isOn = preference.themes.contains(theme.id)
        if isOn {
            chipButton(theme, isOn: true)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentFill)
        } else {
            chipButton(theme, isOn: false)
                .buttonStyle(.bordered)
                .tint(Theme.accent)
        }
    }

    private func chipButton(_ theme: InitialTheme, isOn: Bool) -> some View {
        Button {
            if isOn {
                preference.themes.remove(theme.id)
            } else {
                preference.themes.insert(theme.id)
            }
        } label: {
            Text(theme.name)
                .font(.app(.subheadline, weight: .medium))
        }
        .buttonBorderShape(.capsule)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - Results

    private func recommendationRow(book: Book, reason: String) -> some View {
        Button {
            bookOpening.open(book, from: nil)
        } label: {
            HStack(alignment: .top, spacing: Spacing.sm) {
                BookCoverView(book: book)
                    .frame(width: Spacing.xl)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(book.title)
                        .tText(.cellTitle)
                        .lineLimit(2)
                    Text(book.author)
                        .tText(.meta)
                    if let summary = book.summary, !summary.isEmpty {
                        Text(summary)
                            .tText(.secondary)
                            .lineLimit(2)
                    }
                    Text(reason)
                        .tText(.meta, color: Theme.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the book")
    }

    private var emptyResults: some View {
        ContentUnavailableView {
            Label("No Matches", systemImage: "magnifyingglass")
        } description: {
            Text("Nothing matches these filters. Clear them to see the whole shelf again.")
        } actions: {
            TButton("Clear Filters", style: .secondary) {
                preference = .all
            }
        }
    }

    // MARK: - Data

    private var themeNames: [String: String] {
        guard let catalog else { return [:] }
        return Dictionary(uniqueKeysWithValues: catalog.themes.map { ($0.id, $0.name) })
    }

    private func refresh() {
        let candidates = books.map { book in
            DiscoverableBook(
                id: book.id,
                title: book.title,
                author: book.author,
                themes: book.themes,
                summary: book.summary,
                isPublicDomain: book.catalogID != nil,
                estimatedMinutes: 0
            )
        }
        let history = books
            .filter { $0.readingProgress > 0 }
            .map { DiscoveryHistoryItem(bookID: $0.id, title: $0.title, themes: $0.themes) }
        recommendations = RecommendationEngine.recommend(
            candidates: candidates,
            preference: preference,
            history: history,
            themeNames: themeNames,
            limit: 6
        )
    }
}

