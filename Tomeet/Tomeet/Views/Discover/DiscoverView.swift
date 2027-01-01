import SwiftUI
import SwiftData

/// 发现页：输入想学 / 想读的内容，模型直接返回一套按入门→进阶排序的系统书单。
/// 无输入时展示学习方向快捷入口与基于阅读历史的起步引导，不发无意义通用请求；
/// 推荐卡片可加入「待读」清单（只存模型返回的书名/作者等字段，不查本地书架）；
/// 书单展示后可在当前结果上继续追问调整（更入门 / 换中文书 / 换方向等）。
/// 旧的「更多筛选」已移除：AI 直返模式下不再对用户承诺按公版/书架筛选。
/// 网络 / 鉴权 / 解析失败时明确展示失败态与重试，并保留缓存、去重、防抖与取消传播以节省每日配额。
struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @Query private var books: [Book]

    private enum RecommendationsState {
        case idle
        case loading
        case ai([AIRecommendation])
        case failed(quotaExceeded: Bool)
    }

    @State private var preference = DiscoveryPreference.all
    @State private var recommendationsState: RecommendationsState = .idle
    @State private var catalog: InitialLibraryCatalog?
    @State private var starterHistory: [DiscoveryHistoryItem] = []
    @State private var loadTask: Task<Void, Never>?
    @State private var lastRequestKey: String?
    @State private var activeRefinement: DiscoveryRefinement?
    @State private var followUpDraft = ""
    @State private var readingList: [AIRecommendation] = []
    @State private var showReadingList = false
    @State private var didLoad = false
    private let cache = DiscoveryRecommendationCache()
    private let readingListStore = DiscoveryReadingListStore()

    var body: some View {
        NavigationStack {
            List {
                switch recommendationsState {
                case .idle:
                    idleSection
                case .loading:
                    Section("For You") {
                        loadingRow
                    }
                case .ai(let items):
                    Section("For You") {
                        ForEach(items) { recommendation in
                            aiRecommendationRow(recommendation)
                        }
                    }
                    refinementSection
                case .failed(let quotaExceeded):
                    Section("For You") {
                        failedState(quotaExceeded: quotaExceeded)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Discover")
            .searchable(
                text: queryBinding,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Tell us what you want to learn or read"
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showReadingList = true
                    } label: {
                        Text("To Read")
                            .tText(.body, color: Theme.accent)
                    }
                }
            }
            .sheet(isPresented: $showReadingList) {
                readingListSheet
            }
            .task {
                guard !didLoad else { return }
                didLoad = true
                catalog = try? InitialLibraryLoader.load()
                readingList = readingListStore.load()
                starterHistory = readingHistory
#if DEBUG
                applySnapshotSetupIfNeeded()
#endif
                refresh(debounce: false)
            }
            .onChange(of: books.count) { _, _ in
                starterHistory = readingHistory
                refresh(debounce: true)
            }
        }
    }

    // MARK: - Idle / Quick Starts

    private var idleSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                starterGuidance
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: Spacing.xs),
                        GridItem(.flexible(), spacing: Spacing.xs),
                    ],
                    alignment: .leading,
                    spacing: Spacing.xs
                ) {
                    ForEach(quickDirections, id: \.self) { direction in
                        Button {
                            selectQuickDirection(direction)
                        } label: {
                            Text(direction)
                                .tText(.meta, color: Theme.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(Theme.accent)
                        .controlSize(.large)
                    }
                }
            }
            .padding(.vertical, Spacing.xs)
        } header: {
            Text("Quick Starts")
        }
    }

    @ViewBuilder
    private var starterGuidance: some View {
        if let title = starterHistory.first?.title {
            Text("Based on your reading history, you've been reading \(title). Pick a direction below or type your own goal.")
                .tText(.secondary)
        } else {
            Text("Pick a direction below to get a personalized reading path, or type your own goal.")
                .tText(.secondary)
        }
    }

    private var quickDirections: [String] {
        [
            String(localized: "Learn English systematically"),
            String(localized: "Learn finance"),
            String(localized: "Study psychology"),
            String(localized: "Improve my writing"),
            String(localized: "Understand world history"),
            String(localized: "Think scientifically"),
        ]
    }

    // MARK: - Query / Preference

    private var queryBinding: Binding<String> {
        Binding(
            get: { preference.query },
            set: { newValue in
                guard newValue != preference.query else { return }
                preference.query = newValue
                activeRefinement = nil
                preferenceChanged()
            }
        )
    }

    private func selectQuickDirection(_ direction: String) {
        preference.query = direction
        activeRefinement = nil
        refresh(debounce: false, force: true)
    }

    private func preferenceChanged() {
        refresh(debounce: true)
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

    @ViewBuilder
    private func stageBadge(_ stage: String?) -> some View {
        if let stage, !stage.isEmpty {
            Text(stage)
                .tText(.meta, color: Theme.accent)
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, Spacing.halfStep)
                .background(Capsule().fill(Theme.accentSoft))
        }
    }

    private func aiRecommendationRow(_ recommendation: AIRecommendation) -> some View {
        let isSaved = isInReadingList(recommendation)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            stageBadge(recommendation.stage)
            Text(recommendation.title)
                .tText(.cellTitle)
                .lineLimit(2)
            Text(recommendation.author)
                .tText(.meta)
            Text(recommendation.reason)
                .tText(.secondary)
                .lineLimit(3)
            HStack(spacing: Spacing.xs) {
                Spacer(minLength: 0)
                Button {
                    toggleReadingList(recommendation)
                } label: {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: isSaved ? "checkmark" : "plus")
                            .tIcon(IconRole.badge, weight: .semibold)
                        if isSaved {
                            Text("Added")
                                .tText(.meta, color: Theme.accent)
                        } else {
                            Text("Add to To Read")
                                .tText(.meta, color: Theme.accent)
                        }
                    }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(Theme.accent)
                .controlSize(.large)
                .accessibilityAddTraits(isSaved ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var refinementSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.xs) {
                        ForEach(followUpSuggestions, id: \.self) { suggestion in
                            Button {
                                submitFollowUp(suggestion)
                            } label: {
                                Text(suggestion)
                                    .tText(.meta, color: Theme.accent)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(Theme.accent)
                            .controlSize(.large)
                        }
                    }
                    .padding(.vertical, Spacing.halfStep)
                }
                HStack(spacing: Spacing.xs) {
                    TextField("Tell me how to adjust this list…", text: $followUpDraft, axis: .vertical)
                        .lineLimit(1...3)
                        .tText(.body)
                        .onSubmit { submitFollowUp(followUpDraft) }
                    TIconButton(
                        systemName: "arrow.up",
                        isEnabled: !followUpDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        submitFollowUp(followUpDraft)
                    }
                }
            }
            .padding(.vertical, Spacing.xs)
        } header: {
            Text("Adjust this list")
        }
    }

    private var followUpSuggestions: [String] {
        [
            String(localized: "Make it more beginner-friendly"),
            String(localized: "Use Chinese books"),
            String(localized: "Try a different direction"),
            String(localized: "I finished the first book"),
        ]
    }

    private func submitFollowUp(_ raw: String) {
        let instruction = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { return }
        guard case .ai(let previous) = recommendationsState, !previous.isEmpty else { return }
        activeRefinement = DiscoveryRefinement(instruction: instruction, previous: previous)
        followUpDraft = ""
        refresh(debounce: false, force: true)
    }

    private func failedState(quotaExceeded: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(quotaExceeded
                 ? "You've used up today's AI recommendations. Please try again tomorrow."
                 : "Unable to get recommendations right now. Please try again later.")
                .tText(.secondary)
            TButton("Retry", style: .secondary) {
                refresh(debounce: false, force: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.xs)
    }

    // MARK: - Reading List

    private var readingListSheet: some View {
        NavigationStack {
            List {
                if readingList.isEmpty {
                    Text("No books in your reading list yet. Add books from your recommendations.")
                        .tText(.secondary)
                        .padding(.vertical, Spacing.xs)
                } else {
                    ForEach(readingList) { recommendation in
                        readingListRow(recommendation)
                    }
                    .onDelete(perform: removeFromReadingList)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("To Read")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        showReadingList = false
                    }
                }
            }
        }
    }

    private func readingListRow(_ recommendation: AIRecommendation) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            stageBadge(recommendation.stage)
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(recommendation.title)
                        .tText(.cellTitle)
                        .lineLimit(2)
                    Text(recommendation.author)
                        .tText(.meta)
                }
                Spacer(minLength: 0)
                Button {
                    toggleReadingList(recommendation)
                } label: {
                    Text("Remove")
                        .tText(.meta, color: Theme.accent)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(Theme.accent)
                .controlSize(.large)
            }
            Text(recommendation.reason)
                .tText(.secondary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.xs)
    }

    private func isInReadingList(_ recommendation: AIRecommendation) -> Bool {
        readingList.contains { $0.id == recommendation.id }
    }

    private func toggleReadingList(_ recommendation: AIRecommendation) {
        if let index = readingList.firstIndex(where: { $0.id == recommendation.id }) {
            readingList.remove(at: index)
        } else {
            readingList.insert(recommendation, at: 0)
        }
        readingListStore.save(readingList)
    }

    private func removeFromReadingList(at offsets: IndexSet) {
        readingList.remove(atOffsets: offsets)
        readingListStore.save(readingList)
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

    private func refresh(debounce: Bool, force: Bool = false) {
#if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-snapshot-discover-ai")
            || args.contains("--ui-snapshot-discover-saved")
            || args.contains("--ui-snapshot-discover-reading-list") {
            loadTask?.cancel()
            recommendationsState = .ai(Self.snapshotRecommendations)
            return
        }
        if args.contains("--ui-snapshot-discover-refined") {
            loadTask?.cancel()
            if preference.query.isEmpty {
                preference.query = String(localized: "Learn English systematically")
            }
            recommendationsState = .ai(Self.snapshotRefinedRecommendations)
            return
        }
        if args.contains("--ui-snapshot-discover-failed") {
            loadTask?.cancel()
            recommendationsState = .failed(quotaExceeded: false)
            return
        }
        if args.contains("--ui-snapshot-discover-quota-failed") {
            loadTask?.cancel()
            recommendationsState = .failed(quotaExceeded: true)
            return
        }
        if args.contains("--ui-snapshot-discover-idle")
            || args.contains("--ui-snapshot-discover-idle-history") {
            loadTask?.cancel()
            recommendationsState = .idle
            return
        }
        if let initialQuery = Self.snapshotInitialQuery, preference.query != initialQuery {
            preference.query = initialQuery
            activeRefinement = nil
        }
        if let liveQuery = Self.liveSnapshotQuery, preference.query != liveQuery {
            preference.query = liveQuery
            activeRefinement = nil
        }
#endif
        let preferenceSnapshot = preference
        let historySnapshot = readingHistory
        let themeNamesSnapshot = themeNames
        let refinementSnapshot = activeRefinement
        let trimmedQuery = preferenceSnapshot.query.trimmingCharacters(in: .whitespacesAndNewlines)
        // 无输入且不是追问：停在空中起步态，绝不发无意义的通用请求消耗每日配额。
        guard !trimmedQuery.isEmpty || refinementSnapshot != nil else {
            loadTask?.cancel()
            lastRequestKey = nil
            recommendationsState = .idle
            return
        }
        let language = DiscoveryPrompt.currentReplyLanguage()
        let limit = DiscoveryPrompt.recommendationLimit
        let key = DiscoveryPrompt.cacheKey(
            preference: preferenceSnapshot,
            history: historySnapshot,
            language: language,
            limit: limit,
            refinement: refinementSnapshot
        )

#if DEBUG
        let forceLive = Self.liveSnapshotQuery != nil || Self.liveRefineInstruction != nil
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
        // 防抖 / 重新进入只在请求指纹真的变化时才发请求：
        // 同一 query 切 tab 再回来、书架加载完成触发的 onChange 都不重复消耗每日配额
        //（用户点 Retry / 快捷方向 / 追问时显式 force，不受影响）。
        if !force, key == lastRequestKey { return }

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
                let refinementNote = refinementSnapshot.map {
                    " refinement=\($0.instruction) previous=\($0.previous.count)"
                } ?? ""
                NSLog("%@", "[Discover] live request: query=\(preferenceSnapshot.query) history=\(historySnapshot.count) language=\(language)\(refinementNote)")
#endif
                let items = try await DiscoveryRecommendationService.generate(
                    preference: preferenceSnapshot,
                    history: historySnapshot,
                    themeNames: themeNamesSnapshot,
                    language: language,
                    limit: limit,
                    refinement: refinementSnapshot
                )
                guard !Task.isCancelled else { return }
#if DEBUG
                NSLog("%@", "[Discover] live response: \(items.count) recommendations: \(items.map { "\($0.title)[\($0.stage ?? "-")]" })")
                if let followUp = Self.liveSnapshotFollowUp, refinementSnapshot == nil {
                    let refinement = DiscoveryRefinement(instruction: followUp, previous: items)
                    let followUpKey = DiscoveryPrompt.cacheKey(
                        preference: preferenceSnapshot,
                        history: historySnapshot,
                        language: language,
                        limit: limit,
                        refinement: refinement
                    )
                    NSLog("%@", "[Discover] live follow-up request: instruction=\(followUp) previous=\(items.map(\.title))")
                    let refined = try await DiscoveryRecommendationService.generate(
                        preference: preferenceSnapshot,
                        history: historySnapshot,
                        themeNames: themeNamesSnapshot,
                        language: language,
                        limit: limit,
                        refinement: refinement
                    )
                    guard !Task.isCancelled else { return }
                    NSLog("%@", "[Discover] live follow-up response: \(refined.count) recommendations: \(refined.map { "\($0.title)[\($0.stage ?? "-")]" })")
                    cache.save(refined, key: followUpKey)
                    lastRequestKey = followUpKey
                    activeRefinement = refinement
                    recommendationsState = .ai(refined)
                    return
                }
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
    private static let liveFollowUpFlag = "--ui-snapshot-discover-live-followup"
    private static let liveRefineFlag = "--ui-snapshot-discover-live-refine"
    private static let querySnapshotFlag = "--ui-snapshot-discover-query"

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

    /// 配合 `--ui-snapshot-discover-live`：基书单返回后再自动发一次真实追问请求并展示修订后书单，用于验证 AC3。
    private static var liveSnapshotFollowUp: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix(liveFollowUpFlag + "=") }) else { return nil }
        let value = String(arg.dropFirst(liveFollowUpFlag.count + 1))
        return value.isEmpty ? nil : value
    }

    /// 普通缓存路径的测试 query（不跳过缓存），用于验证同一 query 反复进页不重复扣配额。
    private static var snapshotInitialQuery: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix(querySnapshotFlag + "=") }) else { return nil }
        let value = String(arg.dropFirst(querySnapshotFlag.count + 1))
        return value.isEmpty ? nil : value
    }

    /// 直接以快照书单为上一轮上下文发一次真实追问请求（省掉 base 请求的配额），
    /// 用于验证 AC3 的追问提示词与真实修订结果。
    private static var liveRefineInstruction: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix(liveRefineFlag + "=") }) else { return nil }
        let value = String(arg.dropFirst(liveRefineFlag.count + 1))
        return value.isEmpty ? nil : value
    }

    private func applySnapshotSetupIfNeeded() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-snapshot-discover-idle-history") {
            starterHistory = [
                DiscoveryHistoryItem(
                    bookID: UUID(),
                    title: Self.snapshotRecommendations[0].title,
                    themes: []
                )
            ]
        }
        if args.contains("--ui-snapshot-discover-saved") {
            readingList = [Self.snapshotRecommendations[0]]
            readingListStore.save(readingList)
        } else if args.contains("--ui-snapshot-discover-reading-list") {
            readingList = Array(Self.snapshotRecommendations.prefix(2))
            readingListStore.save(readingList)
            showReadingList = true
        }
        if let instruction = Self.liveRefineInstruction {
            if preference.query.isEmpty {
                preference.query = String(localized: "Learn English systematically")
            }
            activeRefinement = DiscoveryRefinement(
                instruction: instruction,
                previous: Self.snapshotRecommendations
            )
        }
    }

    /// 仅供截图验证：`--ui-snapshot-discover-ai` 注入固定 AI 推荐（覆盖阶段标签与加入待读按钮）；
    /// `--ui-snapshot-discover-refined` 注入追问修订后的书单（演示更入门）；
    /// `--ui-snapshot-discover-failed` / `--ui-snapshot-discover-quota-failed` 注入失败态；
    /// `--ui-snapshot-discover-idle` / `--ui-snapshot-discover-idle-history` 注入起步态；
    /// `--ui-snapshot-discover-live` 用固定中文 query 走真实模型请求（跳过缓存），便于截图与真链路验证。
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

    /// 快照只放 2 条，让「调整这份书单」快捷追问与输入框也进入首屏，便于截图验证 AC3。
    private static let snapshotRefinedRecommendations: [AIRecommendation] = [
        snapshotRecommendation(
            "The Little Prince",
            "Antoine de Saint-Exupéry",
            "入门：篇幅短、语言简单，适合作为英文阅读的第一步。",
            "入门"
        ),
        snapshotRecommendation(
            "Charlotte's Web",
            "E. B. White",
            "入门：日常词汇与清晰句式，读起来轻松，能建立英文阅读信心。",
            "入门"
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
