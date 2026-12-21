import Combine
import SwiftData
import SwiftUI

/// 全屏阅读器外壳：加载 / 错误 / 就绪三分支；底部工具行直达目录、主题设置与书签。
struct ReaderView: View {
    let book: Book
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bookClose) private var bookClose
    @Environment(\.bookCurlTransition) private var curlTransition
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReadingTimeTracker.self) private var readingTracker
    @State private var viewModel: ReaderViewModel
    @State private var showChrome = true
    @State private var chromeHideTask: Task<Void, Never>?
    @State private var showContents = false
    @State private var showThemes = false
    @State private var showListen = false
    @State private var translationRequest: TranslationRequest?
    @State private var askAIRequest: AskAIRequest?
    @State private var noteSheet: NoteSheetItem?

    init(book: Book) {
        self.book = book
        _viewModel = State(initialValue: ReaderViewModel(book: book))
    }

    var body: some View {
        ZStack {
            themeBackground.ignoresSafeArea()
            // 翻页舞台从 loading 阶段就常驻：封面卷开、loading 纸页翻动、落到当前页都靠它。
            ReaderHostView(
                viewModel: viewModel,
                curlTransition: curlTransition,
                onToggleChrome: { toggleChrome() },
                onTranslate: { text in
                    translationRequest = TranslationRequest(text: text)
                },
                onAskAI: { text in
                    askAIRequest = AskAIRequest(text: text)
                },
                onNote: { noteID in
                    if let text = viewModel.session?.document.noteText(for: noteID), !text.isEmpty {
                        noteSheet = NoteSheetItem(id: noteID, text: text)
                        return true
                    }
                    return viewModel.jump(toAnchor: noteID)
                }
            )
            .ignoresSafeArea()
            content
        }
        .foregroundStyle(themeForeground)
        // 状态栏与选择菜单跟随阅读主题的明暗；自动夜间时交给系统外观。
        .preferredColorScheme(readerColorScheme)
        // 顶栏那个 × 只长在就绪态里（`content` 的 `.ready` 分支才有 `topBar`）。
        // 于是加载一旦卡住或失败，整页就没有任何退出口 —— 人被关在阅读器里出不来。
        // 没就绪时在这里补一个。
        .overlay(alignment: .topLeading) {
            if !viewModel.isReady {
                escapeButton
            }
        }
        .onAppear {
            let settings = ReaderSettings.fetchOrCreate(in: modelContext)
            #if DEBUG
            // 仅供截图验证：`--ui-snapshot-theme=ink` 强制切到指定阅读主题。
            if let theme = snapshotTheme() {
                settings.theme = theme
                settings.autoNightTheme = false
                try? modelContext.save()
            }
            // 仅供截图验证：`--ui-snapshot-target=ja` 写入记忆的目标语言；`--ui-snapshot-reset-target` 清掉。
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--ui-snapshot-reset-target") {
                UserDefaults.standard.removeObject(forKey: TranslationPreferences.targetLanguageKey)
            }
            if let arg = args.first(where: { $0.hasPrefix("--ui-snapshot-target=") }),
               let language = TranslationLanguage(rawValue: String(arg.dropFirst("--ui-snapshot-target=".count))) {
                TranslationPreferences.setTargetLanguage(language)
            }
            #endif
            viewModel.modelContext = modelContext
            viewModel.reloadAnnotations()
            viewModel.apply(settings: settings)
            // 首次进入时把系统外观同步给 VM（自动夜间要靠它选主题）。
            viewModel.updateAppearance(isDark: colorScheme == .dark)
            viewModel.loadBook(pageSize: currentSize, safeAreaInsets: currentSafeAreaInsets)
            readingTracker.begin(.reading)
        }
        .onDisappear {
            readingTracker.end(.reading)
            flushReadingTime()
        }
        .task {
            #if DEBUG
            // 仅供录屏验证：`--ui-snapshot-close` 会在进阅读器几秒后自动按一次 ×。
            // 走的是和手指点**完全同一条路径**（真的 `bookClose` 回调），
            // 不然录到的「合书」就不是用户会看到的那一段。
            guard ProcessInfo.processInfo.arguments.contains("--ui-snapshot-close") else { return }
            try? await Task.sleep(for: .seconds(3))
            closeBook(bookClose, orDismiss: dismiss)
            #endif
        }
        .task {
            #if DEBUG
            // 仅供录屏验证：`--ui-snapshot-contents` / `--ui-snapshot-themes`
            // 会在进阅读器后自动展开对应浮层。理由同上面那条 ——
            // 模拟器没有可编程的点击接口，不自己触发就验收不了浮层里的间距。
            let args = ProcessInfo.processInfo.arguments
            let wantsContents = args.contains("--ui-snapshot-contents")
            let wantsThemes = args.contains("--ui-snapshot-themes")
            let wantsFootnote = args.contains("--ui-snapshot-footnote")
            guard wantsContents || wantsThemes || wantsFootnote else { return }
            try? await Task.sleep(for: .seconds(2))
            if wantsFootnote {
                if let id = viewModel.session?.document.anchors.keys.sorted().first,
                   let text = viewModel.session?.document.noteText(for: id) {
                    noteSheet = NoteSheetItem(id: id, text: text)
                }
                return
            }
            if wantsContents {
                showContents = true
            } else {
                showThemes = true
                if let themeArg = args.first(where: { $0.hasPrefix("--ui-snapshot-sheet-theme=") }),
                   let theme = ReaderTheme(rawValue: String(themeArg.dropFirst("--ui-snapshot-sheet-theme=".count))) {
                    try? await Task.sleep(for: .seconds(2))
                    viewModel.settings?.setTheme(theme, isDarkAppearance: colorScheme == .dark)
                    try? modelContext.save()
                    if let settings = viewModel.settings {
                        viewModel.apply(settings: settings)
                    }
                }
            }
            #endif
        }
        .onReceive(readingFlushTimer) { _ in flushReadingTime() }
        .onChange(of: colorScheme) { _, newScheme in
            // 自动夜间开启时系统换外观要跟着换主题
            viewModel.updateAppearance(isDark: newScheme == .dark)
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                viewModel.saveCurrentPosition()
                readingTracker.end(.reading)
                flushReadingTime()
            } else if newPhase == .active {
                readingTracker.begin(.reading)
            }
        }
        .sheet(isPresented: $showContents) {
            ContentsSheet(book: book, viewModel: viewModel)
                .preferredColorScheme(readerColorScheme)
        }
        .sheet(isPresented: $showThemes) {
            ThemesSettingsSheet(
                settings: viewModel.settings ?? ReaderSettings(),
                onThemeChange: {
                    if let settings = viewModel.settings {
                        viewModel.apply(settings: settings)
                    }
                }
            )
            .preferredColorScheme(readerColorScheme)
        }
        .sheet(item: $translationRequest) { request in
            TranslationSheet(
                request: request,
                service: ProviderChatService.resolve(context: modelContext, book: nil)
            )
            .preferredColorScheme(readerColorScheme)
        }
        .sheet(item: $askAIRequest) { request in
            AskAISheet(
                request: request,
                book: book,
                service: ProviderChatService.resolve(context: modelContext, book: book)
            )
            .preferredColorScheme(readerColorScheme)
        }
        .sheet(item: $noteSheet) { item in
            FootnoteSheet(
                text: item.text,
                foreground: themeForeground,
                background: themeBackground
            )
            .preferredColorScheme(readerColorScheme)
        }
        .fullScreenCover(isPresented: $showListen) {
            ListenPlayerView(book: book)
        }
        .onChange(of: showThemes) { _, isPresented in
            if !isPresented, let settings = viewModel.settings {
                viewModel.apply(settings: settings)
            }
        }
    }

    /// 未就绪时的退出口。与就绪态顶栏那个 × 同一个动作、同一个尺寸，只是位置独立 ——
    /// 它不能依赖 `content` 走到哪个分支。
    private var escapeButton: some View {
        circleButton(icon: "xmark", label: "Close book", diameter: chromeControlDiameter) {
            closeBook(bookClose, orDismiss: dismiss)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.xs)
    }

    // MARK: - 主题颜色

    /// 用**解析后**的主题：自动夜间开启时会随系统外观切换。
    private var themeBackground: Color {
        viewModel.resolvedTheme.backgroundColor
    }

    private var themeForeground: Color {
        viewModel.resolvedTheme.textColor
    }

    private var chromeColor: Color {
        themeForeground.opacity(0.8)
    }

    // MARK: - 内容分支

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading:
            // loading 由翻页舞台的纸页翻动承接，这里不再盖任何东西。
            EmptyView()
        case .failed(let message):
            VStack(spacing: Spacing.md) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .tIcon(IconRole.display)
                    .foregroundStyle(themeForeground.opacity(0.6))
                Text(message)
                    .tText(.secondary, color: themeForeground.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Spacing.xl)
                Button("Retry") {
                    viewModel.loadBook(pageSize: currentSize, safeAreaInsets: currentSafeAreaInsets)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentFill)
            }
        case .ready:
            // 卷页要顶到屏幕四边（Apple Books 效果），但正文不能压到灵动岛/Home 指示条。
            // 所以：分页用整屏尺寸，安全区作为额外内衬叠在用户边距之上。
            GeometryReader { proxy in
                let insets = proxy.safeAreaInsets
                let fullSize = CGSize(
                    width: proxy.size.width + insets.leading + insets.trailing,
                    height: proxy.size.height + insets.top + insets.bottom
                )
                ZStack {
                    if showChrome {
                        // 顶栏与底栏都只在**页边距**里：正文区 [103, 796]（安全区 + 44pt 下限）
                        // 之外，所以怎么翻页都不会有字被压在下面。
                        topBar
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .transition(.move(edge: .top).combined(with: .opacity))
                        bottomBar
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    // 用完脚注得能回来。这个按钮**不参与 chrome 自动隐藏** ——
                    // 藏起来用户就找不到回路了（参考 Apple Books 的「↩ 191」）。
                    if viewModel.canReturnFromFootnote {
                        footnoteReturnButton
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: showChrome)
                .onAppear {
                    viewModel.relayout(pageSize: fullSize, safeAreaInsets: Self.contentInsets(from: insets))
                    scheduleChromeHide()
                }
                .onChange(of: fullSize) { _, newSize in
                    viewModel.relayout(pageSize: newSize, safeAreaInsets: Self.contentInsets(from: insets))
                }
            }
        }
    }

    /// 章首页的正文/装饰标题已经显示了章标题，顶栏再来一个就会重复（同一页显示两遍）。
    private var showsChapterTitleInChrome: Bool {
        guard let page = viewModel.session?.pageMap.textPage(globalIndex: viewModel.currentGlobalIndex) else {
            return true
        }
        return !page.displaysChapterTitle
    }

    /// 顶栏：**只有一行**，整行落在上边距里。
    ///
    /// 原来是「章节」+ 章名两行，加上 44pt 的关闭键，整体高约 50pt —— 而上边距只有
    /// `ChapterPager.minimumVerticalMargin`（44pt），排不下就压到正文首行上，两行字叠印。
    /// 收成一行 + 收紧控件尺寸，正好装进去。
    private var topBar: some View {
        HStack(spacing: Spacing.xs) {
            if showsChapterTitleInChrome {
                Text(currentChapterTitle)
                    .tText(.meta, color: chromeColor)
                    .lineLimit(1)
            }
            Spacer()
            circleButton(icon: "xmark", label: "Close book", diameter: chromeControlDiameter) {
                closeBook(bookClose, orDismiss: dismiss)
            }
        }
        // 顶栏高 44pt，正好落在 44pt 的垂直边距里（不再加内边距，否则压到正文）。
        .padding(.horizontal, Spacing.md)
    }

    /// 脚注返回：`↩ 191`（原页码），对齐 Apple Books 的置顶返回条。
    private var footnoteReturnButton: some View {
        Button {
            viewModel.returnFromFootnote()
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "arrow.uturn.backward")
                    .tIcon(IconRole.control, weight: .semibold)
                Text("\(returnPageNumber)")
                    .tText(.meta, color: themeForeground)
                    .monospacedDigit()
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .background(Capsule().fill(.ultraThinMaterial))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Return to page \(returnPageNumber)")
        .padding(Spacing.md)
    }

    /// 跳转前的页码（1-based，与底部页码一致）。
    private var returnPageNumber: Int {
        (viewModel.footnoteReturnIndex ?? 0) + 1
    }

    /// 浮层控件的直径：HIG 的 44pt 最小触控区。
    /// 上边距 = 安全区 + 44pt（`ChapterPager.minimumVerticalMargin`），一行正好放下。
    private var chromeControlDiameter: CGFloat { ReadingStats.minimumHitTarget }

    /// 白底圆形图标按钮：与首页 toolbar 设置图标一致（白底圆 + 强调色图标），保留 44pt 命中区。
    private func circleButton(
        icon: String,
        label: LocalizedStringKey,
        diameter: CGFloat = ReadingStats.minimumHitTarget,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .tIcon(IconRole.control, weight: .semibold)
                .foregroundStyle(Theme.accent)
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(Theme.canvas))
                .overlay(Circle().strokeBorder(Theme.separator.opacity(0.35), lineWidth: 1))
        }
        .accessibilityLabel(label)
    }

    private var currentChapterTitle: String {
        guard let ref = viewModel.session?.pageMap.pageRef(globalIndex: viewModel.currentGlobalIndex),
              let title = viewModel.session?.document.chapters[safe: ref.chapterIndex]?.title,
              !title.isEmpty else {
            return book.title
        }
        return title
    }

    /// 底栏：操作按钮 + 页码**同一行**，整行落在下边距里。
    ///
    /// 原来是一列浮在正文右下角的圆钮（44pt × 2 + 间距 ≈ 100pt 高），直接压在正文末几行上。
    /// 收到边距里之后就再也碰不到正文了 —— 不给它留边距下限（`ChapterPager.minimumVerticalMargin`）
    /// 的话，用户把边距调小又会压回去。
    private var bottomBar: some View {
        HStack(spacing: Spacing.xs) {
            // 目录与主题设置直接放到底栏：常用动作一眼可见，少一次展开。
            circleButton(icon: "list.bullet", label: "Contents", diameter: chromeControlDiameter) {
                showContents = true
                scheduleChromeHide()
            }
            circleButton(icon: "textformat", label: "Themes & Settings", diameter: chromeControlDiameter) {
                showThemes = true
                scheduleChromeHide()
            }
            // 书签：已加则实心。点一下切换，不弹面板（对齐 Apple Books）。
            circleButton(
                icon: viewModel.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark",
                label: viewModel.isCurrentPageBookmarked ? "Remove bookmark" : "Add bookmark",
                diameter: chromeControlDiameter
            ) {
                viewModel.toggleBookmark()
                scheduleChromeHide()
            }
            if book.hasAudio {
                circleButton(icon: "headphones", label: "Listen to audiobook", diameter: chromeControlDiameter) {
                    showListen = true
                    scheduleChromeHide()
                }
            }

            Spacer()

            Text("\(viewModel.currentGlobalIndex + 1) of \(viewModel.totalPages)")
                .tText(.meta, color: themeForeground.opacity(0.7))
                .monospacedDigit()
                .accessibilityLabel("Page \(viewModel.currentGlobalIndex + 1) of \(viewModel.totalPages)")
        }
        .padding(.horizontal, Spacing.md)
    }

    private var currentSize: CGSize {
        UIScreen.current?.bounds.size ?? .zero
    }

    /// 首屏分页发生在 GeometryReader 布局之前，从 window scene 取安全区。
    private var currentSafeAreaInsets: ContentInsets {
        ContentInsets(UIWindowScene.currentSafeAreaInsets)
    }

    /// SwiftUI.EdgeInsets → ContentInsets。放在 View 层转换，
    /// 让 ContentInsets 保持不依赖 SwiftUI（它要在后台分页线程上用）。
    private static func contentInsets(from insets: EdgeInsets) -> ContentInsets {
        ContentInsets(top: insets.top, leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing)
    }

    // MARK: - 阅读时长统计

    /// 每 10 秒把内存中的时长增量写入 SwiftData；失败则保留待下次重试。
    private let readingFlushTimer = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    private func flushReadingTime() {
        let totals = readingTracker.pending
        guard totals != .zero else { return }
        do {
            try DailyReading.add(
                readSeconds: totals.readSeconds,
                listenSeconds: totals.listenSeconds,
                on: Date(),
                to: modelContext
            )
            try ReadingRecord.add(
                readSeconds: totals.readSeconds,
                listenSeconds: totals.listenSeconds,
                bookID: book.id,
                bookTitle: book.title,
                on: Date(),
                to: modelContext
            )
            readingTracker.reset()
        } catch {
            // 写入失败保留 pending，下个周期重试
        }
    }

    // MARK: - Chrome visibility

    #if DEBUG
    private func snapshotTheme() -> ReaderTheme? {
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix("--ui-snapshot-theme=") }) else { return nil }
        return ReaderTheme(rawValue: String(arg.dropFirst("--ui-snapshot-theme=".count)))
    }
    #endif

    /// 阅读主题的明暗决定状态栏与选择菜单的明暗；自动夜间交给系统外观。
    private var readerColorScheme: ColorScheme? {
        guard let settings = viewModel.settings, !settings.autoNightTheme else { return nil }
        return viewModel.resolvedTheme.isDark ? .dark : .light
    }

    private func toggleChrome() {
        showChrome.toggle()
        if showChrome {
            scheduleChromeHide()
        } else {
            chromeHideTask?.cancel()
        }
    }

    private func scheduleChromeHide() {
        chromeHideTask?.cancel()
        chromeHideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                showChrome = false
            }
        }
    }
}

// MARK: - Array helper

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// 点开脚注角标后展示的注文。
struct NoteSheetItem: Identifiable {
    let id: String
    let text: String
}
