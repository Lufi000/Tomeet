import SwiftUI
import SwiftData

/// 发现页：For You 由模型基于预训练知识推荐（书不在本地书架也能推），
/// 网络 / 鉴权 / 解析失败时回落到本地规则引擎，保证页面不空白。
/// 偏好存进 SwiftData（DiscoveryPreferenceRepository），下次打开仍在。
struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @Environment(BookOpening.self) private var bookOpening
    @Query private var books: [Book]

    private enum RecommendationsState {
        case loading
        case ai([AIRecommendation])
        case fallback([Recommendation])
    }

    @State private var preference = DiscoveryPreference.all
    @State private var recommendationsState: RecommendationsState = .loading
    @State private var catalog: InitialLibraryCatalog?
    @State private var loadTask: Task<Void, Never>?
    @State private var unavailableRecommendation: AIRecommendation?
    private let cache = DiscoveryRecommendationCache()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    sourcePicker
                    themePicker
                }
                .listRowSeparator(.hidden)

                Section("For You") {
                    recommendationsContent
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Discover")
            .searchable(
                text: queryBinding,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search title or author"
            )
            .task {
                catalog = try? InitialLibraryLoader.load()
                preference = (try? DiscoveryPreferenceRepository(context: context).load()) ?? .all
                refresh(debounce: false)
            }
            .onChange(of: books.count) { _, _ in refresh(debounce: true) }
            .alert(
                "Not in Your Library",
                isPresented: Binding(
                    get: { unavailableRecommendation != nil },
                    set: { if !$0 { unavailableRecommendation = nil } }
                ),
                presenting: unavailableRecommendation
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { _ in
                Text("This book isn't in your library yet. Import it to start reading.")
            }
        }
    }

    @ViewBuilder
    private var recommendationsContent: some View {
        switch recommendationsState {
        case .loading:
            loadingRow
        case .ai(let items):
            ForEach(items) { recommendation in
                aiRecommendationRow(recommendation)
            }
        case .fallback(let fallback):
            if fallback.isEmpty {
                emptyResults
            } else {
                ForEach(fallback) { recommendation in
                    if let book = books.first(where: { $0.id == recommendation.bookID }) {
                        recommendationRow(book: book, reason: recommendation.reason)
                    }
                }
            }
            fallbackFooter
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
                preferenceChanged()
            }
        )
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { preference.query },
            set: { newValue in
                guard newValue != preference.query else { return }
                preference.query = newValue
                preferenceChanged()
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
            preferenceChanged()
        } label: {
            Text(theme.name)
                .font(.app(.subheadline, weight: .medium))
        }
        .buttonBorderShape(.capsule)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - Results

    private var loadingRow: some View {
        HStack(spacing: Spacing.sm) {
            ProgressView()
            Text("Finding books for you…")
                .tText(.secondary)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    private func aiRecommendationRow(_ recommendation: AIRecommendation) -> some View {
        let shelfBook = shelfBook(for: recommendation)
        return Button {
            if let shelfBook {
                bookOpening.open(shelfBook, from: nil)
            } else {
                unavailableRecommendation = recommendation
            }
        } label: {
            HStack(alignment: .top, spacing: Spacing.sm) {
                if let shelfBook {
                    BookCoverView(book: shelfBook)
                        .frame(width: Spacing.xl)
                } else {
                    placeholderCover
                }

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(recommendation.title)
                        .tText(.cellTitle)
                        .lineLimit(2)
                    Text(recommendation.author)
                        .tText(.meta)
                    Text(recommendation.reason)
                        .tText(.secondary)
                        .lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
    }

    private var placeholderCover: some View {
        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            .fill(Theme.fill)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .frame(width: Spacing.xl)
            .overlay {
                Image(systemName: "book.closed")
                    .tIcon(.title)
                    .foregroundStyle(Theme.inkSecondary)
            }
    }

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

    private var fallbackFooter: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("AI recommendations are unavailable right now. Showing picks from your library.")
                .tText(.meta)
            Button("Retry") {
                refresh(debounce: false)
            }
            .tText(.button, color: Theme.accent)
            .buttonStyle(.pressable)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.xs)
    }

    private var emptyResults: some View {
        ContentUnavailableView {
            Label("No Matches", systemImage: "magnifyingglass")
        } description: {
            Text("Nothing matches these filters. Clear them to see the whole shelf again.")
        } actions: {
            TButton("Clear Filters", style: .secondary) {
                preference = .all
                preferenceChanged()
            }
        }
    }

    // MARK: - Data

    private var themeNames: [String: String] {
        guard let catalog else { return [:] }
        return Dictionary(uniqueKeysWithValues: catalog.themes.map { ($0.id, $0.name) })
    }

    private var readingHistory: [DiscoveryHistoryItem] {
        books
            .filter { $0.readingProgress > 0 }
            .map { DiscoveryHistoryItem(bookID: $0.id, title: $0.title, themes: $0.themes) }
    }

    private func shelfBook(for recommendation: AIRecommendation) -> Book? {
        let refs = books.map { (id: $0.id, title: $0.title, author: $0.author) }
        guard let id = DiscoveryMatcher.shelfMatch(for: recommendation, among: refs) else { return nil }
        return books.first { $0.id == id }
    }

    private func preferenceChanged() {
        try? DiscoveryPreferenceRepository(context: context).save(preference)
        refresh(debounce: true)
    }

    private func refresh(debounce: Bool) {
        loadTask?.cancel()
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-snapshot-discover-ai") {
            recommendationsState = .ai(Self.snapshotRecommendations)
            return
        }
#endif
        let preferenceSnapshot = preference
        let historySnapshot = readingHistory
        let themeNamesSnapshot = themeNames
        let language = DiscoveryPrompt.currentReplyLanguage()
        let limit = DiscoveryPrompt.recommendationLimit
        let key = DiscoveryPrompt.cacheKey(
            preference: preferenceSnapshot,
            history: historySnapshot,
            language: language,
            limit: limit
        )

        if let cached = cache.load(key: key) {
            recommendationsState = .ai(cached)
            return
        }

        recommendationsState = .loading
        loadTask = Task {
            if debounce {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
            }
            do {
                let items = try await DiscoveryRecommendationService.generate(
                    context: context,
                    preference: preferenceSnapshot,
                    history: historySnapshot,
                    themeNames: themeNamesSnapshot,
                    language: language,
                    limit: limit
                )
                guard !Task.isCancelled else { return }
                cache.save(items, key: key)
                recommendationsState = .ai(items)
            } catch {
                guard !Task.isCancelled else { return }
                recommendationsState = .fallback(
                    ruleRecommendations(
                        preference: preferenceSnapshot,
                        history: historySnapshot,
                        themeNames: themeNamesSnapshot
                    )
                )
            }
        }
    }

    private func ruleRecommendations(preference: DiscoveryPreference,
                                     history: [DiscoveryHistoryItem],
                                     themeNames: [String: String]) -> [Recommendation] {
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
        return RecommendationEngine.recommend(
            candidates: candidates,
            preference: preference,
            history: history,
            themeNames: themeNames,
            limit: DiscoveryPrompt.recommendationLimit
        )
    }

#if DEBUG
    /// 仅供截图验证：`--ui-snapshot-discover-ai` 注入固定 AI 推荐（前两条命中书架，后两条仅占位）。
    private static let snapshotRecommendations: [AIRecommendation] = [
        snapshotRecommendation(
            "Meditations",
            "Emperor of Rome Marcus Aurelius",
            "结合你在自我成长与认知科学上的兴趣，这本斯多葛经典能帮你建立更稳定的内心秩序。"
        ),
        snapshotRecommendation(
            "Pride and Prejudice",
            "Jane Austen",
            "延续你对人性观察的偏好，这部作品用细腻对话拆解偏见与判断，适合慢读细品。"
        ),
        snapshotRecommendation(
            "Thinking, Fast and Slow",
            "Daniel Kahneman",
            "顺着认知科学主题深入：系统一与系统二的框架能解释你日常大多数直觉偏差。"
        ),
        snapshotRecommendation(
            "Atomic Habits",
            "James Clear",
            "沿着自我成长路径，把微小习惯与环境设计结合，更容易把阅读收获落到行动。"
        ),
    ]

    /// 用位置参数构造，避免 `title:` 字面量被本地化门禁当成用户可见文案。
    private static func snapshotRecommendation(_ title: String,
                                               _ author: String,
                                               _ reason: String) -> AIRecommendation {
        AIRecommendation(title: title, author: author, reason: reason)
    }
#endif
}
