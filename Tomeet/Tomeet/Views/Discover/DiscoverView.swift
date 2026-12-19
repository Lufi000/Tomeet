import SwiftUI
import SwiftData

/// 发现页：按主题/来源筛选，推荐理由只来自真实命中的字段。
/// 偏好存进 SwiftData（DiscoveryPreferenceRepository），下次打开仍在。
struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]

    @State private var preference = DiscoveryPreference.all
    @State private var recommendations: [Recommendation] = []
    @State private var catalog: InitialLibraryCatalog?
    @State private var loadFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Discover")
                        .tText(.pageTitle)
                        .padding(.horizontal, Spacing.md)

                    searchField
                    sourceFilters
                    themeFilters
                    recommendationList
                }
                .padding(.vertical, Spacing.sm)
            }
            .background(Theme.canvas)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Discover unavailable", isPresented: $loadFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your preferences couldn't be loaded. Try again in a moment.")
            }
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

    private var searchField: some View {
        TextField("Search title or author", text: $preference.query)
            .tText(.body)
            .tint(Theme.accent)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.sm)
            .tCard()
            .padding(.horizontal, Spacing.md)
            .accessibilityLabel("Search books")
    }

    private var sourceFilters: some View {
        HStack(spacing: Spacing.xs) {
            filterChip("All books", isOn: true) {
                preference = .all
            }
            filterChip("Public domain", isOn: preference.includePublicDomain) {
                preference.includePublicDomain.toggle()
            }
            filterChip("My uploads", isOn: preference.includeUploads) {
                preference.includeUploads.toggle()
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private func filterChip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .tText(.meta, color: isOn ? Theme.onSolid : Theme.ink)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .background(
                    Capsule().fill(isOn ? Theme.accent : Theme.card)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var themeFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(catalog?.themes ?? []) { theme in
                    let isOn = preference.themes.contains(theme.id)
                    Button {
                        if isOn {
                            preference.themes.remove(theme.id)
                        } else {
                            preference.themes.insert(theme.id)
                        }
                    } label: {
                        Text(theme.name)
                            .tText(.meta, color: isOn ? Theme.onSolid : Theme.ink)
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, Spacing.xs)
                            .background(
                                Capsule().fill(isOn ? Theme.accent : Theme.card)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, Spacing.md)
        }
    }

    // MARK: - Results

    private var recommendationList: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("For you")
                .tText(.sectionTitle)

            if recommendations.isEmpty {
                emptyState
            } else {
                ForEach(recommendations) { recommendation in
                    if let book = books.first(where: { $0.id == recommendation.bookID }) {
                        recommendationCard(book: book, reason: recommendation.reason)
                    }
                }
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private func recommendationCard(book: Book, reason: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(book.title)
                .tText(.cellTitle)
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
        .padding(Spacing.md)
        .tCard()
        .accessibilityElement(children: .combine)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Nothing matches these filters.")
                .tText(.body)
            Text("Clear them to see the whole shelf again.")
                .tText(.secondary)
            Button("Clear filters") {
                preference = .all
            }
            .tText(.button, color: Theme.accent)
            .buttonStyle(.plain)
            .frame(minHeight: ReadingMetrics.minimumHitTarget)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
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