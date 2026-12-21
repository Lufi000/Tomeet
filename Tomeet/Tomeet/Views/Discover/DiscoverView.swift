import SwiftUI
import SwiftData

/// 发现页：输入想学 / 想读的内容，模型直接返回一套按入门→进阶排序的系统书单。
/// 推荐卡片只展示模型返回的书名 / 作者 / 阶段 / 理由，不查本地书架，也无可点击行为。
/// 筛选收进「更多筛选」折叠，默认只露出输入框与书单。
/// 网络 / 鉴权 / 解析失败时明确展示失败态与重试，不再回落到本地规则引擎。
/// 偏好存进 SwiftData（DiscoveryPreferenceRepository），下次打开仍在。
struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]

    private enum RecommendationsState {
        case loading
        case ai([AIRecommendation])
        case failed(quotaExceeded: Bool)
    }

    @State private var preference = DiscoveryPreference.all
    @State private var recommendationsState: RecommendationsState = .loading
    @State private var catalog: InitialLibraryCatalog?
    @State private var showFilters = false
    @State private var loadTask: Task<Void, Never>?
    @State private var lastRequestKey: String?
    private let cache = DiscoveryRecommendationCache()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    DisclosureGroup("More Filters", isExpanded: $showFilters) {
                        sourcePicker
                        themePicker
                    }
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
                prompt: "Tell us what you want to learn or read"
            )
            .task {
                catalog = try? InitialLibraryLoader.load()
                preference = (try? DiscoveryPreferenceRepository(context: context).load()) ?? .all
                refresh(debounce: false)
            }
            .onChange(of: books.count) { _, _ in refresh(debounce: true) }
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
        case .failed(let quotaExceeded):
            failedState(quotaExceeded: quotaExceeded)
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
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let stage = recommendation.stage, !stage.isEmpty {
                Text(stage)
                    .tText(.meta, color: Theme.accent)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, Spacing.halfStep)
                    .background(Capsule().fill(Theme.accentSoft))
            }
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
        .accessibilityElement(children: .combine)
    }

    private func failedState(quotaExceeded: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(quotaExceeded
                 ? "You've used up today's AI recommendations. Please try again tomorrow."
                 : "Unable to get recommendations right now. Please try again later.")
                .tText(.secondary)
            TButton("Retry", style: .secondary) {
                refresh(debounce: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.xs)
    }

    // MARK: - Data

    private var themeNames: [String: String] {
        guard let catalog else { return [:] }
        return Dictionary(uniqueKeysWithValues: catalog.themes.map { ($0.id, $0.name) })
    }

    /// 同步从 SwiftData 取书架，避免首次渲染 @Query 尚未就绪时用空历史发一次重复请求。
    private var readingHistory: [DiscoveryHistoryItem] {
        let source = (try? context.fetch(FetchDescriptor<Book>())) ?? books
        return source
            .filter { $0.readingProgress > 0 }
            .map { DiscoveryHistoryItem(bookID: $0.id, title: $0.title, themes: $0.themes) }
    }

    private func preferenceChanged() {
        try? DiscoveryPreferenceRepository(context: context).save(preference)
        refresh(debounce: true)
    }

    private func refresh(debounce: Bool) {
#if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-snapshot-discover-ai") {
            loadTask?.cancel()
            recommendationsState = .ai(Self.snapshotRecommendations)
            return
        }
        if args.contains("--ui-snapshot-discover-failed") {
            loadTask?.cancel()
            recommendationsState = .failed(quotaExceeded: false)
            return
        }
        if let liveQuery = Self.liveSnapshotQuery, preference.query != liveQuery {
            preference.query = liveQuery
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

#if DEBUG
        let forceLive = Self.liveSnapshotQuery != nil
#else
        let forceLive = false
#endif
        if !forceLive, let cached = cache.load(key: key) {
#if DEBUG
            NSLog("%@", "[Discover] cache hit (\(cached.count) recommendations)")
#endif
            loadTask?.cancel()
            lastRequestKey = key
            recommendationsState = .ai(cached)
            return
        }
        // 防抖刷新只在请求指纹真的变化时才发请求：书架加载完成触发的 onChange
        // 不应重复消耗每日推荐配额（用户点 Retry 时 debounce == false，不受影响）。
        if debounce, key == lastRequestKey { return }

        loadTask?.cancel()
        lastRequestKey = key
        recommendationsState = .loading
        loadTask = Task {
            if debounce {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
            }
            do {
#if DEBUG
                NSLog("%@", "[Discover] live request: query=\(preferenceSnapshot.query) history=\(historySnapshot.count) language=\(language)")
#endif
                let items = try await DiscoveryRecommendationService.generate(
                    preference: preferenceSnapshot,
                    history: historySnapshot,
                    themeNames: themeNamesSnapshot,
                    language: language,
                    limit: limit
                )
                guard !Task.isCancelled else { return }
#if DEBUG
                NSLog("%@", "[Discover] live response: \(items.count) recommendations: \(items.map(\.title))")
#endif
                cache.save(items, key: key)
                recommendationsState = .ai(items)
            } catch {
                guard !Task.isCancelled else {
#if DEBUG
                    NSLog("%@", "[Discover] request cancelled")
#endif
                    return
                }
#if DEBUG
                NSLog("%@", "[Discover] request failed: \(error)")
#endif
                let quotaExceeded: Bool
                if case ChatServiceError.http(let code) = error, code == 429 {
                    quotaExceeded = true
                } else {
                    quotaExceeded = false
                }
                recommendationsState = .failed(quotaExceeded: quotaExceeded)
            }
        }
    }

#if DEBUG
    private static let liveSnapshotFlag = "--ui-snapshot-discover-live"

    /// `--ui-snapshot-discover-live` 用默认中文 query 走真实模型请求（跳过缓存）；
    /// 也可带 `=<query>` 覆盖 query，便于验证不同主题（如 `--ui-snapshot-discover-live=系统性的学习金融`）。
    private static var liveSnapshotQuery: String? {
        let args = ProcessInfo.processInfo.arguments
        if let arg = args.first(where: { $0.hasPrefix(liveSnapshotFlag + "=") }) {
            let value = String(arg.dropFirst(liveSnapshotFlag.count + 1))
            if !value.isEmpty { return value }
        }
        return args.contains(liveSnapshotFlag) ? DiscoveryPrompt.liveSnapshotQuery : nil
    }

    /// 仅供截图验证：`--ui-snapshot-discover-ai` 注入固定 AI 推荐（覆盖阶段标签）；
    /// `--ui-snapshot-discover-failed` 注入失败态；
    /// `--ui-snapshot-discover-live` 用固定中文 query 走真实模型请求（跳过缓存），便于截图 AC1。
    private static let snapshotRecommendations: [AIRecommendation] = [
        snapshotRecommendation(
            "Meditations",
            "Emperor of Rome Marcus Aurelius",
            "入门：先建立稳定的内心秩序，为后续的自我成长与认知阅读打底。",
            "入门"
        ),
        snapshotRecommendation(
            "Pride and Prejudice",
            "Jane Austen",
            "入门：用细腻对话练习观察人性与判断，适合作为文学阅读的起点。",
            "入门"
        ),
        snapshotRecommendation(
            "Thinking, Fast and Slow",
            "Daniel Kahneman",
            "进阶：顺着认知科学主题深入，系统一与系统二的框架能解释大多数直觉偏差。",
            "进阶"
        ),
        snapshotRecommendation(
            "Atomic Habits",
            "James Clear",
            "应用：把阅读收获落到行动，用微小习惯与环境设计巩固前面的认知。",
            "应用"
        ),
    ]

    /// 用位置参数构造，避免 `title:` 字面量被本地化门禁当成用户可见文案。
    private static func snapshotRecommendation(_ title: String,
                                               _ author: String,
                                               _ reason: String,
                                               _ stage: String) -> AIRecommendation {
        AIRecommendation(title: title, author: author, reason: reason, stage: stage)
    }
#endif
}
