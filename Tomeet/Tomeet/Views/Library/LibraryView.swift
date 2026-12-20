import SwiftUI
import SwiftData

enum LibraryViewMode: String, CaseIterable {
    case grid
    case list
}

enum LibrarySortMode: String, CaseIterable, Identifiable {
    case recent, title, author, manual
    var id: String { rawValue }
}

enum LibraryGroupMode: String, CaseIterable, Identifiable {
    case all
    case byTheme

    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return String(localized: "All")
        case .byTheme: return String(localized: "By Theme")
        }
    }
}

/// 书架内容。**不带自己的 `NavigationStack`** —— 首页的 sheet 与设置里的 push
/// 各自提供导航容器，这里只负责内容、搜索、导入与排序菜单。
struct LibraryView: View {
    @Query private var books: [Book]
    @Environment(\.modelContext) private var modelContext
    @Environment(AudioPlayerService.self) private var audioPlayer
    /// 翻开一本书前先收起外层（sheet 或设置），再由外层调用 `bookOpening.open`。
    let onStartReading: (Book) -> Void
    /// 以 sheet 呈现时提供，给用户一个显式的关闭按钮；push 进设置时为 nil（系统返回键）。
    let onClose: (() -> Void)?

    @State private var viewMode: LibraryViewMode = .grid
    @State private var sortMode: LibrarySortMode = .recent
    @State private var groupMode: LibraryGroupMode = .all
    @State private var shelfFilter: ShelfFilter = .all
    @State private var presentedListen: Book?
    @State private var peekBook: Book?
    /// 各书籍封面在全局坐标系中的位置。
    @State private var coverFrames: [UUID: CGRect] = [:]
    @State private var bookToDelete: Book?
    @State private var showImportDialog = false
    @State private var showFileImporter = false
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var deleteError: Error?
    @State private var catalog: InitialLibraryCatalog?

    /// 常驻欢迎语 —— 有书没书都显示（已确认的产品决定）。
    private static let welcomeTitle = String(localized: "Welcome to the Book Store.")
    private static let welcomeSubtitle =
        String(localized: "You can live your whole life without ever noticing the beauty of the world around you. Reading lets you glimpse it.")

    init(onClose: (() -> Void)? = nil, onStartReading: @escaping (Book) -> Void) {
        self.onClose = onClose
        self.onStartReading = onStartReading
    }

    private var sortedBooks: [Book] {
        books.sorted { a, b in
            switch sortMode {
            case .recent: Book.sortRecentlyOpened(a, b)
            case .title: Book.sortTitle(a, b)
            case .author: Book.sortAuthor(a, b)
            case .manual: Book.sortManual(a, b)
            }
        }
    }

    /// 搜索只过滤本地书架：书名 / 作者 / 主题名。
    private var visibleBooks: [Book] {
        let onShelf = sortedBooks.filter {
            shelfFilter.admits(catalogID: $0.catalogID, sourceFileName: $0.sourceFileName)
        }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return onShelf }
        return onShelf.filter { book in
            if book.title.localizedStandardContains(query) { return true }
            if book.author.localizedStandardContains(query) { return true }
            return themeNames(of: book).contains { $0.localizedStandardContains(query) }
        }
    }

    private func themeNames(of book: Book) -> [String] {
        guard let catalog else { return [] }
        return catalog.themes.filter { book.themes.contains($0.id) }.map(\.name)
    }

    private var booksByTheme: [(theme: InitialTheme, books: [Book])] {
        guard let catalog else { return [] }
        return catalog.themes.compactMap { theme in
            let themeBooks = visibleBooks.filter { $0.themes.contains(theme.id) }
            return themeBooks.isEmpty ? nil : (theme, themeBooks)
        }
    }

    var body: some View {
        libraryDialogs
            .overlay { peekOverlay }
            // 未读弹层要盖住整屏：导航栏和搜索框藏在弹层下面，否则会浮在卡片上。
            .toolbar(peekBook == nil ? .visible : .hidden, for: .navigationBar)
    }

    /// 内容 + 导航 + 工具栏。
    private var libraryChrome: some View {
        libraryContent
            .background(Theme.canvas)
            .navigationTitle("Library")
            .searchable(
                text: $searchText,
                isPresented: $isSearchPresented,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search title, author, or theme"
            )
            .toolbar { libraryToolbar }
    }

    /// 弹层、菜单与后台任务。与 `libraryChrome` 分开，避免修饰符链过长拖垮类型推断。
    private var libraryDialogs: some View {
        libraryChrome
            .fullScreenCover(item: $presentedListen) { book in
                ListenPlayerView(book: book)
            }
            .bookImportPresentation(isPresented: $showFileImporter)
            .confirmationDialog(
                "Import Books",
                isPresented: $showImportDialog,
                titleVisibility: .visible
            ) {
                Button("iCloud") { showFileImporter = true }
            } message: {
                Text(BookImporter.importDialogMessage)
            }
            .alert("Remove Failed", isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )) {
                Button("OK") { deleteError = nil }
            } message: {
                Text(deleteError?.localizedDescription ?? String(localized: "Unknown error"))
            }
            .confirmationDialog("Remove Book", isPresented: Binding(
                get: { bookToDelete != nil },
                set: { if !$0 { bookToDelete = nil } }
            ), titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let book = bookToDelete {
                        deleteBook(book)
                    }
                }
                Button("Cancel", role: .cancel) {
                    bookToDelete = nil
                }
            } message: {
                if let book = bookToDelete {
                    Text("“\(book.title)” will be removed from your library.")
                }
            }
            .onPreferenceChange(BookCoverFramePreferenceKey.self) { coverFrames = $0 }
            .task {
                catalog = try? InitialLibraryLoader.load()
                #if DEBUG
                openPeekForSnapshotIfRequested()
                openBookForSnapshotIfRequested()
                openSearchForSnapshotIfRequested()
                openImportForSnapshotIfRequested()
                #endif
            }
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder
    private var libraryToolbar: some ToolbarContent {
        if let onClose {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done", action: onClose)
                    .accessibilityLabel("Close library")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                showImportDialog = true
            } label: {
                Image(systemName: "doc.badge.plus").tIcon(IconRole.control)
            }
            .accessibilityLabel("Import books")

            libraryMenu
        }
    }

    private var libraryMenu: some View {
        Menu {
            Picker("View", selection: $viewMode) {
                Image(systemName: "square.grid.2x2").tag(LibraryViewMode.grid)
                Image(systemName: "list.bullet").tag(LibraryViewMode.list)
            }
            Picker("Sort by", selection: $sortMode) {
                Text("Recent").tag(LibrarySortMode.recent)
                Text("Title").tag(LibrarySortMode.title)
                Text("Author").tag(LibrarySortMode.author)
                Text("Manual").tag(LibrarySortMode.manual)
            }
            Picker("Group by", selection: $groupMode) {
                Text(LibraryGroupMode.all.label).tag(LibraryGroupMode.all)
                Text(LibraryGroupMode.byTheme.label).tag(LibraryGroupMode.byTheme)
            }
        } label: {
            Image(systemName: "ellipsis").tIcon(IconRole.control)
        }
        .accessibilityLabel("More options")
    }

    // MARK: - 页头

    private var welcome: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(Self.welcomeTitle)
                .tText(.cellTitle)
            Text(Self.welcomeSubtitle)
                .tText(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - 内容

    /// 公版书架 / 我的导入 之间的切换。搜索与分组都在这个过滤结果之上继续生效。
    private var shelfFilterBar: some View {
        Picker("Shelf", selection: $shelfFilter) {
            ForEach(ShelfFilter.allCases) { filter in
                Text(filter.displayName).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .tint(Theme.accent)
        .padding(.horizontal, Spacing.md)
        .accessibilityLabel("Filter library")
    }

    @ViewBuilder
    private var libraryContent: some View {
        if books.isEmpty {
            emptyState
        } else if hasNothingToShow {
            noResultsScreen
        } else if groupMode == .all {
            if viewMode == .grid {
                gridContent(for: visibleBooks)
            } else {
                listContent(for: visibleBooks)
            }
        } else {
            themedContent
        }
    }

    private var hasNothingToShow: Bool {
        Self.hasNothingToShow(
            visibleCount: visibleBooks.count,
            themeSectionCount: booksByTheme.count,
            groupByTheme: groupMode == .byTheme
        )
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                welcome
                TEmptyState(
                    illustration: "EmptyStateReading",
                    message: "Import a book and meet the mind inside."
                ) {
                    TButton("Import Book", style: .primary) {
                        showImportDialog = true
                    }
                }
            }
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.xl)
            .frame(maxWidth: .infinity)
        }
    }

    private var themedContent: some View {
        ScrollView {
            LazyVStack(spacing: Spacing.lg, pinnedViews: [.sectionHeaders]) {
                welcome
                shelfFilterBar
                ForEach(booksByTheme, id: \.theme.id) { section in
                    Section {
                        bookGrid(section.books)
                            .padding(.horizontal, Spacing.md)
                    } header: {
                        themeHeader(section.theme)
                    }
                }
            }
            .padding(.top, Spacing.sm)
        }
    }

    private func themeHeader(_ theme: InitialTheme) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(theme.name).tText(.sectionTitle)
            Text(theme.description)
                .tText(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.xs)
        .background(Theme.canvas)
    }

    private func gridContent(for bookList: [Book]) -> some View {
        ScrollView {
            LazyVStack(spacing: Spacing.lg) {
                welcome
                shelfFilterBar
                bookGrid(bookList)
                    .padding(.horizontal, Spacing.md)
            }
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
    }

    /// 两列等宽。
    private func bookGrid(_ bookList: [Book]) -> some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: Spacing.sm),
                GridItem(.flexible(), spacing: Spacing.sm),
            ],
            alignment: .leading,
            spacing: Spacing.lg
        ) {
            ForEach(bookList) { book in
                BookGridCell(book: book) {
                    openBook(book)
                } onDelete: {
                    bookToDelete = book
                }
            }
        }
    }

    private var isFiltering: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var noResultsText: String {
        if isFiltering { return String(localized: "No books match “\(searchText)”.") }
        if shelfFilter != .all { return String(localized: "No books on this shelf yet.") }
        return String(localized: "No books in this view.")
    }

    /// 三条内容路径**共用**的判断点。抽成 static 是为了能被测试钉住。
    static func hasNothingToShow(
        visibleCount: Int,
        themeSectionCount: Int,
        groupByTheme: Bool
    ) -> Bool {
        groupByTheme ? themeSectionCount == 0 : visibleCount == 0
    }

    @ViewBuilder
    private var noResultsScreen: some View {
        ScrollView {
            VStack(spacing: Spacing.sm) {
                welcome
                shelfFilterBar
                if isFiltering {
                    ContentUnavailableView.search(text: searchText)
                        .padding(.top, Spacing.lg)
                } else {
                    ContentUnavailableView {
                        Label("No Books", systemImage: "books.vertical")
                    } description: {
                        Text(noResultsText)
                    } actions: {
                        TButton("Show All Books", style: .secondary) {
                            shelfFilter = .all
                        }
                    }
                    .padding(.top, Spacing.lg)
                }
            }
            .padding(.top, Spacing.sm)
        }
    }

    private func listContent(for bookList: [Book]) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: Spacing.sm) {
                welcome
                shelfFilterBar
            }
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.xs)
            .background(Theme.canvas)

            List(bookList) { book in
                Button {
                    openBook(book)
                } label: {
                    HStack(spacing: Spacing.sm) {
                        BookCoverView(book: book)
                            .frame(width: Spacing.xl)
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: BookCoverFramePreferenceKey.self,
                                        value: [book.id: proxy.frame(in: .global)]
                                    )
                                }
                            }
                        VStack(alignment: .leading, spacing: Spacing.halfStep) {
                            Text(book.title).tText(.cellTitle).lineLimit(1)
                            Text(book.author).tText(.meta).lineLimit(1)
                        }
                        Spacer()
                        if let progress = book.progressText {
                            Text(progress).tText(.meta).monospacedDigit()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        deleteBook(book)
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
        }
        .background(Theme.canvas)
    }

    // MARK: - 打开与删除

    /// 未读（NEW）书先弹详情卡片；读过的书直接翻开。
    private func startReading(_ book: Book) {
        onStartReading(book)
    }

    private func openBook(_ book: Book) {
        if book.showsNewBadge {
            peekBook = book
        } else {
            startReading(book)
        }
    }

    #if DEBUG
    /// 仅供录屏验证：`--ui-snapshot-peek` 自动点开书架里第一本未读书的弹层。
    private func openPeekForSnapshotIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--ui-snapshot-peek"),
              let book = sortedBooks.first(where: \.showsNewBadge) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            peekBook = book
        }
    }

    /// 仅供录屏验证：`--ui-snapshot-open` 点开第一本有进度的书（没有就给它一点进度）。
    private func openBookForSnapshotIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--ui-snapshot-open"),
              let book = sortedBooks.first else { return }
        if book.showsNewBadge {
            book.readingProgress = 0.35
            try? modelContext.save()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            openBook(book)
        }
    }

    /// 仅供录屏验证：`--ui-snapshot-search <关键词>` 直接进入搜索态并填入关键词。
    private func openSearchForSnapshotIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--ui-snapshot-search"), i + 1 < args.count else { return }
        searchText = args[i + 1]
        isSearchPresented = true
    }

    /// 仅供录屏验证：`--ui-snapshot-import` 直接拉起导入 Action Sheet。
    private func openImportForSnapshotIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--ui-snapshot-import") else { return }
        showImportDialog = true
    }
    #endif

    /// 未读书籍弹层；收放动画由弹层自管理，父视图只负责装/卸。
    @ViewBuilder
    private var peekOverlay: some View {
        if let book = peekBook {
            UnreadBookPeekView(
                book: book,
                sourceFrame: coverFrames[book.id],
                onDismiss: { peekBook = nil },
                onStartReading: {
                    peekBook = nil
                    startReading(book)
                },
                onListen: {
                    peekBook = nil
                    presentedListen = book
                },
                onRemove: { bookToDelete = book }
            )
        }
    }

    private func deleteBook(_ book: Book) {
        audioPlayer.unloadIfCurrent(bookID: book.id)
        do {
            try BookDeletionService.delete(book: book, modelContext: modelContext)
        } catch {
            deleteError = error
        }
        bookToDelete = nil
    }
}
