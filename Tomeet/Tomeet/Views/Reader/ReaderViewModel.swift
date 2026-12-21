import Foundation
import Observation
import SwiftData
import UIKit

/// 阅读器状态机：加载/分页（后台）/就绪/失败；位置持久化写入 Book。
@MainActor
@Observable
final class ReaderViewModel {
    enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var session: ReaderSession?
    private(set) var totalPages = 0
    private(set) var currentGlobalIndex = 0
    var pageSize: CGSize = .zero
    /// 最近一次由 View 层注入的安全区；重新分页时要沿用。
    private(set) var safeAreaInsets: ContentInsets = .zero
    var settings: ReaderSettings?
    /// 系统当前是否深色外观。自动夜间主题靠它决定用哪套主题，所以也参与重新分页。
    var isDarkAppearance: Bool = false

    /// 此刻实际生效的主题（自动夜间开启时会随系统外观变化）。
    /// 存成可观察属性：主题变化时阅读页面只重上色，不触发重新分页。
    private(set) var resolvedTheme: ReaderTheme = .paper

    let book: Book
    /// 当前生效的分页参数。渲染端（ReaderPageVC）必须读它拿内衬，
    /// 否则会和分页时的换行宽度不一致，导致文字错位。
    private(set) var paginationContext: PaginationContext?
    /// 本次进入是否从存档位置恢复（决定入场时是否播放「快速翻到当前页」）。
    let hasRestoredLocation: Bool
    private var restoredLocation: ReaderLocation?
    private var loadTask: Task<Void, Never>?
    private var lastAppliedFontSize: CGFloat?
    private var lastAppliedLineSpacing: CGFloat?
    private var lastAppliedParagraphSpacing: CGFloat?
    private var lastAppliedFirstLineIndent: CGFloat?
    private var lastAppliedLineHeightMultiple: CGFloat?
    private var lastAppliedHorizontalMargin: CGFloat?
    private var lastAppliedVerticalMargin: CGFloat?
    private let provider: @MainActor (String) -> URL?
    private let persistence: @MainActor (Book, ReaderLocation, Double) -> Void

    init(
        book: Book,
        provider: @escaping @MainActor (String) -> URL? = ReaderViewModel.defaultProvider,
        persistence: @escaping @MainActor (Book, ReaderLocation, Double) -> Void = ReaderViewModel.persist
    ) {
        self.book = book
        self.provider = provider
        self.persistence = persistence
        let restored = book.currentLocation.flatMap { ReaderLocation(encoded: $0) }
        restoredLocation = restored
        hasRestoredLocation = restored != nil
    }

    var isReady: Bool { phase == .ready }

    static func defaultProvider(_ sourceFileName: String) -> URL? {
        let appSupportURL = BookSourceResolver.directoryURL(forSourceFileName: sourceFileName)
        if FileManager.default.fileExists(atPath: appSupportURL.path) {
            return appSupportURL
        }
        return Bundle.main.url(forResource: sourceFileName, withExtension: nil, subdirectory: "Books")
    }

    static func persist(_ book: Book, _ location: ReaderLocation, _ progress: Double) {
        book.currentLocation = location.encoded
        book.readingProgress = min(max(progress, 0), 1)
        book.lastOpenedDate = .now
        try? book.modelContext?.save()
    }

    private static func makePaginationContext(
        pageSize: CGSize,
        safeAreaInsets: ContentInsets,
        settings: ReaderSettings?
    ) -> PaginationContext {
        var context = PaginationContext(pageSize: pageSize)
        context.safeAreaInsets = safeAreaInsets
        // 底部系统 toolbar 的玻璃按钮是浮在整屏纸页上的，窗口安全区里没有它的高度；
        // 给它让出一行 44pt，否则末行（含下伸部）会压到按钮下面。零安全区的离屏/单测路径不加。
        if safeAreaInsets.bottom > 0 {
            context.safeAreaInsets.bottom += ReadingStats.minimumHitTarget
        }
        if let settings {
            context.fontSize = settings.fontSize
            context.lineSpacing = CGFloat(settings.lineSpacing)
            context.paragraphSpacing = CGFloat(settings.paragraphSpacing)
            context.firstLineIndent = CGFloat(settings.firstLineIndent)
            context.lineHeightMultiple = CGFloat(settings.lineHeightMultiple)
            context.horizontalInset = CGFloat(settings.horizontalMargin)
            // 下限兜住浮层：边距调得再小，正文也不会排到顶栏章名/底部按钮底下。
            context.verticalInset = max(CGFloat(settings.verticalMargin), ChapterPager.minimumVerticalMargin)
        }
        return context
    }

    @MainActor private static var prewarmTask: Task<Void, Never>?

    /// 后台预热最近在读的书：首页出现时就把解析/分页结果放进缓存，
    /// 用户点开时直接命中，不会在封面上再翻一串空白纸页等 loading。
    @MainActor
    static func prewarm(book: Book, settings: ReaderSettings, pageSize: CGSize, safeAreaInsets: ContentInsets = .zero) {
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        guard book.format == .epub || book.format == .audiobook else { return }
        let context = makePaginationContext(pageSize: pageSize, safeAreaInsets: safeAreaInsets, settings: settings)
        if ReaderSessionCache.shared.contains(book: book, context: context) { return }
        if prewarmTask != nil { return }
        guard let source = book.sourceFileName, let bookURL = defaultProvider(source) else { return }
        prewarmTask = Task { @MainActor in
            defer { Self.prewarmTask = nil }
            _ = try? await ReaderSessionCache.shared.loadEntry(book: book, context: context) {
                let document = try EPUBParser.parseBook(at: bookURL)
                let pages = ChapterPager.paginate(book: document, context: context)
                return ReaderSessionCache.Entry(document: document, pages: pages)
            }
        }
    }

    /// pageSize 为**整屏**尺寸；safeAreaInsets 由 View 层传入，叠加在用户边距之上。
    func loadBook(pageSize: CGSize, safeAreaInsets: ContentInsets = .zero) {
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        self.safeAreaInsets = safeAreaInsets
        let isRetryAfterFailure: Bool
        if case .failed = phase {
            isRetryAfterFailure = true
        } else {
            isRetryAfterFailure = false
        }

        var context = Self.makePaginationContext(pageSize: pageSize, safeAreaInsets: safeAreaInsets, settings: settings)
        if settings != nil {
            context.theme = resolvedTheme
        }

        guard context != self.paginationContext || isRetryAfterFailure else { return }
        loadTask?.cancel()
        paginationContext = context
        self.pageSize = pageSize
        guard let source = book.sourceFileName, let bookURL = provider(source) else {
            phase = .failed("Book source not found: \(book.sourceFileName ?? "(none)")")
            return
        }
        // 最近在读的书：解析/分页结果还在缓存里，同步就绪，不再翻空白页等 loading。
        if let cached = ReaderSessionCache.shared.entry(for: book, context: context) {
            install(document: cached.document, pages: cached.pages)
            return
        }
        phase = .loading
        loadTask = Task { [weak self] in
            do {
                let entry = try await ReaderSessionCache.shared.loadEntry(book: book, context: context) {
                    let document = try EPUBParser.parseBook(at: bookURL)
                    let pages = ChapterPager.paginate(book: document, context: context)
                    return ReaderSessionCache.Entry(document: document, pages: pages)
                }
                guard !Task.isCancelled, let self else { return }
                self.install(document: entry.document, pages: entry.pages)
            } catch is CancellationError {
                // 用户退出/尺寸变化导致取消：忽略
            } catch {
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    func relayout(pageSize: CGSize, safeAreaInsets: ContentInsets = .zero) {
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        guard pageSize != self.pageSize || safeAreaInsets != self.safeAreaInsets else { return }
        self.pageSize = pageSize
        self.safeAreaInsets = safeAreaInsets
        if let session {
            restoredLocation = session.location(forGlobalIndex: currentGlobalIndex) ?? restoredLocation
        }
        loadBook(pageSize: pageSize, safeAreaInsets: safeAreaInsets)
    }

    func settle(globalIndex: Int) {
        currentGlobalIndex = globalIndex
        // 用户离开了脚注落点就不再提供「返回」——但落在落点本身要保留，
        // 因为程序化翻页也会走 settle（animated 跳转触发 didFinishAnimating）。
        if let destination = footnoteDestination, globalIndex != destination {
            footnoteReturnIndex = nil
            footnoteDestination = nil
        }
        saveCurrentPosition()
    }

    // MARK: - 脚注跳转（bug.md：角标无法跳转、跳转后应能返回）

    /// 跳转前的原页索引；非 nil 时阅读器顶部显示「↩ 原页码」。
    private(set) var footnoteReturnIndex: Int?
    /// 本次跳转的落点，用于判断用户是否还停在脚注处。
    private var footnoteDestination: Int?

    var canReturnFromFootnote: Bool { footnoteReturnIndex != nil }

    /// 跳到锚点（脚注正文）。找不到锚点时返回 false，调用方可退回原行为。
    @discardableResult
    func jump(toAnchor anchorID: String) -> Bool {
        guard let session,
              let location = session.document.anchors[anchorID],
              let index = session.globalIndex(for: location)
        else { return false }
        footnoteReturnIndex = currentGlobalIndex
        footnoteDestination = index
        currentGlobalIndex = index
        return true
    }

    /// 从脚注跳回跳转前的原页。
    func returnFromFootnote() {
        guard let index = footnoteReturnIndex else { return }
        footnoteReturnIndex = nil
        footnoteDestination = nil
        currentGlobalIndex = index
    }

    func jump(toChapter chapterIndex: Int) {
        guard let session,
              let location = session.document.chapters.indices.contains(chapterIndex)
                  ? ReaderLocation(chapterIndex: chapterIndex, charOffset: 0)
                  : nil,
              let index = session.globalIndex(for: location)
        else { return }
        currentGlobalIndex = index
        saveCurrentPosition()
    }

    /// 系统外观变化。自动夜间开启时主题会跟着变，所以可能触发重新分页。
    func updateAppearance(isDark: Bool) {
        guard isDark != isDarkAppearance else { return }
        isDarkAppearance = isDark
        apply(settings: settings ?? ReaderSettings())
    }

    func apply(settings newSettings: ReaderSettings) {
        settings = newSettings
        // 主题只影响颜色、不影响排版：解析后的主题变了只需重上色（渲染端观察 resolvedTheme 完成），
        // 不必重新解析/分页整本书。
        resolvedTheme = newSettings.resolvedTheme(isDarkAppearance: isDarkAppearance)
        let needsRepagination = lastAppliedFontSize == nil
            || lastAppliedLineSpacing == nil
            || lastAppliedParagraphSpacing == nil
            || lastAppliedFirstLineIndent == nil
            || lastAppliedLineHeightMultiple == nil
            || lastAppliedHorizontalMargin == nil
            || lastAppliedVerticalMargin == nil
            || lastAppliedFontSize != newSettings.fontSize
            || lastAppliedLineSpacing != CGFloat(newSettings.lineSpacing)
            || lastAppliedParagraphSpacing != CGFloat(newSettings.paragraphSpacing)
            || lastAppliedFirstLineIndent != CGFloat(newSettings.firstLineIndent)
            || lastAppliedLineHeightMultiple != CGFloat(newSettings.lineHeightMultiple)
            || lastAppliedHorizontalMargin != CGFloat(newSettings.horizontalMargin)
            || lastAppliedVerticalMargin != CGFloat(newSettings.verticalMargin)
        lastAppliedFontSize = newSettings.fontSize
        lastAppliedLineSpacing = CGFloat(newSettings.lineSpacing)
        lastAppliedParagraphSpacing = CGFloat(newSettings.paragraphSpacing)
        lastAppliedFirstLineIndent = CGFloat(newSettings.firstLineIndent)
        lastAppliedLineHeightMultiple = CGFloat(newSettings.lineHeightMultiple)
        lastAppliedHorizontalMargin = CGFloat(newSettings.horizontalMargin)
        lastAppliedVerticalMargin = CGFloat(newSettings.verticalMargin)
        guard needsRepagination, pageSize != .zero else { return }
        // 重新分页会保留当前阅读位置。
        loadBook(pageSize: pageSize, safeAreaInsets: safeAreaInsets)
    }

    func saveCurrentPosition() {
        guard let session,
              let location = session.location(forGlobalIndex: currentGlobalIndex)
        else { return }
        persistence(book, location, session.document.progress(at: location))
    }

    // MARK: - 书签与高亮

    /// 由 View 层在 onAppear 注入。没有它时标注功能整体降级（不崩，只是不可用）。
    var modelContext: ModelContext?

    private(set) var bookmarks: [Bookmark] = []
    private(set) var highlights: [Highlight] = []

    func reloadAnnotations() {
        guard let modelContext else { return }
        bookmarks = AnnotationStore.bookmarks(for: book.id, in: modelContext)
        highlights = AnnotationStore.highlights(for: book.id, in: modelContext)
    }

    /// 当前页里已有的书签。
    ///
    /// 判定用「书签落点在本页区间内」而不是「等于本页首字符」：
    /// 用户改字号后重新分页，页首偏移会变，精确相等会让书签看起来凭空消失。
    var currentBookmark: Bookmark? {
        guard let session,
              let ref = session.pageMap.pageRef(globalIndex: currentGlobalIndex),
              let page = session.pageMap.textPage(globalIndex: currentGlobalIndex)
        else { return nil }
        let range = page.characterRange
        return bookmarks.first { $0.chapterIndex == ref.chapterIndex && range.contains($0.charOffset) }
    }

    var isCurrentPageBookmarked: Bool { currentBookmark != nil }

    /// 切换当前页书签。没有 modelContext 时静默忽略。
    func toggleBookmark() {
        guard let modelContext, let location = currentPageLocation else { return }
        _ = try? AnnotationStore.toggleBookmark(
            at: location,
            snippet: currentPageSnippet,
            bookID: book.id,
            in: modelContext
        )
        reloadAnnotations()
    }

    /// 当前页的阅读位置（页首字符）。书签锚点存它。
    var currentPageLocation: ReaderLocation? {
        session?.location(forGlobalIndex: currentGlobalIndex)
    }

    /// 当前页开头的一小段正文，用于书签列表预览。
    var currentPageSnippet: String {
        guard let session,
              let page = session.pageMap.textPage(globalIndex: currentGlobalIndex)
        else { return "" }
        let text = page.text.string
            .replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(80))
    }

    /// 某一章的高亮，供渲染时按区间上色。
    func highlights(chapterIndex: Int) -> [Highlight] {
        highlights.filter { $0.chapterIndex == chapterIndex }
    }

    /// 给当前页的一段文字加高亮。`range` 是**章内 canonical 偏移**。
    @discardableResult
    func addHighlight(range: NSRange, color: HighlightColor, text: String) -> Highlight? {
        guard let modelContext, range.length > 0 else { return nil }
        let highlight = try? AnnotationStore.addHighlight(
            chapterIndex: currentChapterIndex,
            range: range,
            color: color,
            text: text,
            bookID: book.id,
            in: modelContext
        )
        reloadAnnotations()
        return highlight
    }

    func removeHighlight(_ highlight: Highlight) {
        guard let modelContext else { return }
        try? AnnotationStore.remove(highlight, in: modelContext)
        reloadAnnotations()
    }

    var currentChapterIndex: Int {
        session?.pageMap.pageRef(globalIndex: currentGlobalIndex)?.chapterIndex ?? 0
    }

    func removeBookmark(_ bookmark: Bookmark) {
        guard let modelContext else { return }
        try? AnnotationStore.remove(bookmark, in: modelContext)
        reloadAnnotations()
    }

    /// 跳到某个标注所在位置。
    func jump(to location: ReaderLocation) {
        guard let session, let index = session.globalIndex(for: location) else { return }
        currentGlobalIndex = index
        saveCurrentPosition()
    }

    // MARK: - 内部

    private func install(document: BookDocument, pages: [PaginatedChapter]) {
        // 预置书库里没有导入时的页数；第一次打开时顺手用正文长度补上，
        // 成长尺子才能按真实厚度而不是默认 1.8cm 摆书脊。
        if book.pageCount == nil {
            book.pageCount = max(1, document.totalCharacters / 1_800)
            try? book.modelContext?.save()
        }
        let pageMap = ReaderPageMap(chapterPages: pages)
        let session = ReaderSession(document: document, pageMap: pageMap)
        self.session = session
        let chapters = document.chapters
        let start = (restoredLocation ?? ReaderLocation(chapterIndex: 0, charOffset: 0))
            .clamped(chapterCount: chapters.count, chapterLengths: chapters.map(\.textLength))
        var index = session.globalIndex(for: start) ?? 0
        // 首次打开、且正好落在封面页上时往后挪一页。否则「翻开」露出来的还是封面本身 ——
        // 封面飞走又原样出现，看着像盖了两层。
        // 只在**没有存档位置**时挪：读过的书必须回到读到的哪一页，那是另一回事。
        if restoredLocation == nil,
           pageMap.textPage(globalIndex: index)?.isImageOnly == true,
           index + 1 < pageMap.totalPages {
            index += 1
        }
        currentGlobalIndex = index
        totalPages = pageMap.totalPages
        phase = .ready
    }
}
