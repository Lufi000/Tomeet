import SwiftUI
import SwiftData

/// 首页：继续在读的书 + 全部书的横向书架。
struct HomeView: View {
    /// 进「书架」的入口（顶栏左侧）。
    let onOpenLibrary: () -> Void
    /// 进设置（顶栏右侧）。
    let onOpenSettings: () -> Void

    @Query private var books: [Book]
    @Environment(BookOpening.self) private var bookOpening
    @Environment(\.modelContext) private var modelContext
    @State private var presentedListen: Book?
    /// 各书封面在全局坐标系中的位置，翻开动效据此从原位起飞。
    @State private var coverFrames: [UUID: CGRect] = [:]
    /// 本次启动是否已经自动续读过 —— 保证一次启动只弹一次。
    @State private var didAutoResume = false
    @State private var showImportDialog = false
    @State private var showFileImporter = false

    private var carouselBooks: [Book] {
        CarouselData.books(books)
    }

    private var currentBook: Book? {
        carouselBooks.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if carouselBooks.isEmpty {
                    emptyState
                } else {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        if let currentBook {
                            continueSection(currentBook)
                        }
                        librarySection
                    }
                    .padding(.vertical, Spacing.sm)
                }
            }
            .background(Theme.groupedCanvas)
            .navigationTitle("Home")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onOpenLibrary) {
                        Image(systemName: "books.vertical").tIcon(IconRole.control)
                    }
                    .accessibilityLabel("Library")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape").tIcon(IconRole.control)
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .confirmationDialog(
                "Import Books",
                isPresented: $showImportDialog,
                titleVisibility: .visible
            ) {
                Button("iCloud") { showFileImporter = true }
            } message: {
                Text(BookImporter.importDialogMessage)
            }
            .bookImportPresentation(isPresented: $showFileImporter)
        }
        .onChange(of: books, initial: false) { _, newBooks in
            reconcileStaleSelections(with: newBooks)
        }
        .fullScreenCover(item: $presentedListen) { book in
            ListenPlayerView(book: book)
        }
        .onPreferenceChange(BookCoverFramePreferenceKey.self) { coverFrames = $0 }
        .onAppear {
            openReaderForSnapshotIfRequested()
            resumeReadingIfNeeded()
            prewarmRecentBookIfNeeded()
        }
    }

    // MARK: - 继续阅读

    private func continueSection(_ book: Book) -> some View {
        let started = book.readingProgress > 0
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(started ? "Continue Reading" : "Start Reading")
                .tText(.sectionTitle)
                .padding(.horizontal, Spacing.md)

            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(alignment: .top, spacing: Spacing.sm) {
                    BookCoverView(book: book, style: .shelf)
                        .frame(width: Spacing.xxl)
                        .shelfShadow()
                        .background {
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: BookCoverFramePreferenceKey.self,
                                    value: [book.id: proxy.frame(in: .global)]
                                )
                            }
                        }

                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(book.title)
                            .tText(.cellTitle)
                            .lineLimit(2)
                        Text(book.author)
                            .tText(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: Spacing.xs)
                        if started {
                            ProgressView(value: book.readingProgress)
                                .tint(Theme.accent)
                            Text(progressLine(book))
                                .tText(.meta)
                                .monospacedDigit()
                        } else {
                            Text("Not started yet")
                                .tText(.meta)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                TButton(started ? "Continue Reading" : "Start Reading", style: .primary) {
                    openBook(book)
                }
                if book.hasAudio {
                    Button("Listen") {
                        presentedListen = book
                    }
                    .font(.app(.headline, weight: .semibold))
                    .tint(Theme.accent)
                    .frame(minHeight: ReadingStats.minimumHitTarget)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(Spacing.sm)
            .tCard(radius: Radius.lg)
            .padding(.horizontal, Spacing.md)
        }
    }

    private func progressLine(_ book: Book) -> String {
        // 已经开始的书至少显示 1%，避免「0% read」与进度条并排。
        let percent = max(1, Int((book.readingProgress * 100).rounded()))
        return String(localized: "\(percent)% read")
    }

    // MARK: - 书架

    private var librarySection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Your Library")
                    .tText(.sectionTitle)
                Spacer()
                Button("See All", action: onOpenLibrary)
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: ReadingStats.minimumHitTarget)
            }
            .padding(.horizontal, Spacing.md)

            BookCarouselView(books: carouselBooks) { book in
                openBook(book)
            }
        }
    }

    // MARK: - 空态

    private var emptyState: some View {
        TEmptyState(
            illustration: "EmptyStateContinue",
            title: "Nothing to Read Yet",
            message: "Import a book and it will appear here, ready to open."
        ) {
            TButton("Import Book", style: .primary) {
                showImportDialog = true
            }
        }
        .padding(.top, Spacing.xxl)
    }

    // MARK: - 动作

    /// 启动后直接回到在读的那一页（Apple Books 的行为）。
    ///
    /// 每次启动只自动进一次：`didAutoResume` 挡住二次触发，所以关掉阅读器退回书架后
    /// 不会又被弹进去。没有可续读的书就安静停在首页。
    private func resumeReadingIfNeeded() {
        guard !didAutoResume else { return }
        didAutoResume = true
        #if DEBUG
        // 截屏钩子：停在首页，不自动进阅读器。
        if ProcessInfo.processInfo.arguments.contains("--ui-snapshot-home") { return }
        #endif
        guard bookOpening.request == nil else { return }  // 截图钩子已经开了就不抢
        guard let book = ResumeTarget.book(in: books) else { return }
        // 冷启动时封面还没上报位置，不传原位坐标，避免封面从屏幕中央凭空长出。
        bookOpening.open(book, from: nil)
    }

    private func openBook(_ book: Book) {
        bookOpening.open(book, from: coverFrames[book.id])
    }

    /// 全屏页打开期间书可能在 Library 里被删除,对账清掉指向已删对象的选中态。
    private func reconcileStaleSelections(with currentBooks: [Book]) {
        let ids = Set(currentBooks.map(\.id))
        bookOpening.closeIfDeleted(existingIDs: ids)
        if let book = presentedListen, !ids.contains(book.id) { presentedListen = nil }
    }

    /// 预热最近在读的书：解析/分页挪到首页出现时的后台，点开阅读器直接命中缓存。
    private func prewarmRecentBookIfNeeded() {
        guard let book = books
            .filter({ $0.format == .epub && ($0.currentLocation != nil || $0.readingProgress > 0) })
            .max(by: { ($0.lastOpenedDate ?? .distantPast) < ($1.lastOpenedDate ?? .distantPast) })
        else { return }
        let settings = ReaderSettings.fetchOrCreate(in: modelContext)
        ReaderViewModel.prewarm(
            book: book,
            settings: settings,
            pageSize: UIScreen.current?.bounds.size ?? .zero,
            safeAreaInsets: ContentInsets(UIWindowScene.currentSafeAreaInsets)
        )
    }

    /// 仅供截图验证：`xcrun simctl launch <udid> com.ivy.Tomeet --ui-snapshot-reader`
    /// 会直接打开在读第一本书的阅读器。
    private func openReaderForSnapshotIfRequested() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--ui-snapshot-reader"),
              let first = carouselBooks.first else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            // 仅供录屏验证：`--ui-snapshot-resume` 给书塞一个靠后的存档位置，验入场「快速翻到当前页」。
            if args.contains("--ui-snapshot-resume") {
                first.currentLocation = ReaderLocation(chapterIndex: 999, charOffset: 3000).encoded
            }
            openBook(first)
        }
        #endif
    }
}
