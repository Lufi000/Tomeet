import SwiftUI
import UIKit

/// 单页卷页翻页宿主：ReaderPagerController（Metal 卷页）+ Coordinator（状态/页面缓存/快照）。
struct ReaderHostView: UIViewControllerRepresentable {
    let viewModel: ReaderViewModel
    var curlTransition: BookCurlTransition?
    var onToggleChrome: (() -> Void)?
    var onTranslate: ((String) -> Void)?
    var onAskAI: ((String) -> Void)?
    /// 点击脚注角标：返回 true 表示已处理（例如弹注文面板），false 则退回跳转锚点。
    var onNote: ((String) -> Bool)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            viewModel: viewModel,
            curlTransition: curlTransition,
            onToggleChrome: onToggleChrome,
            onTranslate: onTranslate,
            onAskAI: onAskAI,
            onNote: onNote
        )
    }

    func makeUIViewController(context: Context) -> ReaderPagerController {
        let pager = ReaderPagerController()
        pager.delegate = context.coordinator
        context.coordinator.pager = pager
        pager.attach(transition: context.coordinator.curlTransition)
        return pager
    }

    func updateUIViewController(_ pager: ReaderPagerController, context: Context) {
        context.coordinator.viewModel = viewModel
        context.coordinator.curlTransition = curlTransition
        context.coordinator.onToggleChrome = onToggleChrome
        context.coordinator.onTranslate = onTranslate
        context.coordinator.onAskAI = onAskAI
        context.coordinator.onNote = onNote
        pager.attach(transition: curlTransition)
        context.coordinator.applyThemeIfNeeded()
        context.coordinator.reconcile(pager)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, ReaderPagerDelegate {
        var viewModel: ReaderViewModel
        var curlTransition: BookCurlTransition?
        var onToggleChrome: (() -> Void)?
        var onTranslate: ((String) -> Void)?
        var onAskAI: ((String) -> Void)?
        var onNote: ((String) -> Bool)?
        weak var pager: ReaderPagerController?
        private var pages: [Int: UIViewController] = [:]
        private var shownGlobalIndex: Int?
        private var appliedTheme: ReaderTheme?
        /// 上次排版会话的标识；换边距/字号/旋转会重建 session，此时必须清掉旧页缓存。
        private var cachedSessionID: ObjectIdentifier?
        /// 上次渲染时的高亮指纹，用于判断缓存页是否需要重画。
        private var appliedHighlightSignature = ""
        /// 入场快速翻页只播一次（每次打开阅读器是一个新的 Coordinator）。
        private var hasPlayedEntrance = false

        init(
            viewModel: ReaderViewModel,
            curlTransition: BookCurlTransition? = nil,
            onToggleChrome: (() -> Void)? = nil,
            onTranslate: ((String) -> Void)? = nil,
            onAskAI: ((String) -> Void)? = nil,
            onNote: ((String) -> Bool)? = nil
        ) {
            self.viewModel = viewModel
            self.curlTransition = curlTransition
            self.onToggleChrome = onToggleChrome
            self.onTranslate = onTranslate
            self.onAskAI = onAskAI
            self.onNote = onNote
        }

        func applyThemeIfNeeded() {
            let theme = viewModel.resolvedTheme
            guard appliedTheme != theme else { return }
            appliedTheme = theme
            for case let pageVC as ReaderPageVC in pages.values {
                pageVC.apply(theme: theme)
            }
            pager?.paperColor = UIColor(theme.backgroundColor).curlRGBA()
            pager?.invalidateTextures()
        }

        func reconcile(_ pager: ReaderPagerController) {
            if let session = viewModel.session {
                let id = ObjectIdentifier(session)
                if id != cachedSessionID {
                    cachedSessionID = id
                    pages.removeAll()
                    shownGlobalIndex = nil
                    appliedTheme = nil
                    pager.invalidateTextures()
                }
            }
            // 高亮增删改色后，缓存页里的是旧底色 —— 整体作废重画。
            let signature = highlightSignature()
            if signature != appliedHighlightSignature {
                appliedHighlightSignature = signature
                pages.removeAll()
                shownGlobalIndex = nil
                pager.invalidateTextures()
            }
            switch viewModel.phase {
            case .loading:
                return
            case .failed:
                pager.contentFailed()
                return
            case .ready:
                break
            }
            let target = viewModel.currentGlobalIndex
            guard target >= 0, target < viewModel.totalPages else { return }
            if let shown = shownGlobalIndex {
                if shown != target {
                    // 只在相邻翻页时播卷页动画；跳转（脚注/目录/书签）直接就位，避免长距离卷页。
                    let animated = abs(target - shown) == 1
                    let direction: PageTurnDirection = target > shown ? .forward : .backward
                    shownGlobalIndex = target
                    if animated {
                        pager.flip(from: shown, to: target, direction: direction)
                    } else {
                        pager.cancelActiveFlip()
                        if let viewController = page(for: target) {
                            pager.showPage(viewController, at: target)
                        }
                    }
                }
            } else {
                shownGlobalIndex = target
                let plan = entrancePlanIfNeeded(target: target)
                // 交给 pager 决定何时露出真实页面：封面还没卷开/还在 loading 翻页时先排队。
                pager.deliverContent(initialIndex: target, entrancePlan: plan)
                runCurlSnapshotDemoIfNeeded(on: pager, startIndex: target)
            }
            trimCache(around: target)
        }

        /// 重新进入阅读（有存档位置）时：扇形连翻几页落到当前页；当前就在首页时不需要过渡。
        private func entrancePlanIfNeeded(target: Int) -> EntranceRifflePlan? {
            guard !hasPlayedEntrance else { return nil }
            hasPlayedEntrance = true
            guard viewModel.hasRestoredLocation,
                  !UIAccessibility.isReduceMotionEnabled
            else { return nil }
            return EntranceRifflePlan.plan(target: target)
        }

        /// 仅供录屏验证：`--ui-snapshot-curl` 就绪后自动向前翻三页，用来看卷页渲染。
        private func runCurlSnapshotDemoIfNeeded(on pager: ReaderPagerController, startIndex: Int) {
            #if DEBUG
            guard ProcessInfo.processInfo.arguments.contains("--ui-snapshot-curl") else { return }
            Task { @MainActor [weak self, weak pager] in
                try? await Task.sleep(for: .seconds(3))
                for _ in 0..<3 {
                    guard let self, let pager else { return }
                    let from = self.shownGlobalIndex ?? startIndex
                    let to = from + 1
                    guard to < self.viewModel.totalPages else { return }
                    self.shownGlobalIndex = to
                    self.viewModel.settle(globalIndex: to)
                    pager.flip(from: from, to: to, direction: .forward)
                    try? await Task.sleep(for: .seconds(1.6))
                }
                // 再往回翻一页，验证 backward 方向。
                guard let self, let pager else { return }
                let from = self.shownGlobalIndex ?? startIndex
                let to = from - 1
                guard to >= 0 else { return }
                self.shownGlobalIndex = to
                self.viewModel.settle(globalIndex: to)
                pager.flip(from: from, to: to, direction: .backward)
            }
            #endif
        }

        private func page(for index: Int) -> UIViewController? {
            guard index >= 0, index < viewModel.totalPages else { return nil }
            if let cached = pages[index] { return cached }
            guard let text = viewModel.session?.pageMap.textPage(globalIndex: index) else { return nil }
            let theme = viewModel.resolvedTheme
            // 内衬必须取自分页上下文：分页算换行宽度、这里算文字位置，两边不一致就会错位。
            let insets = viewModel.paginationContext?.resolvedInsets.uiEdgeInsets ?? Self.defaultInsets
            let pageVC = ReaderPageVC(theme: theme, insets: insets)
            let chapterIndex = viewModel.session?.pageMap.pageRef(globalIndex: index)?.chapterIndex ?? 0
            pageVC.configure(text: text, highlights: viewModel.highlights(chapterIndex: chapterIndex))
            pageVC.onHighlight = { [weak self] chapterRange, selectedText, color in
                self?.viewModel.addHighlight(range: chapterRange, color: color, text: selectedText)
            }
            pageVC.onTranslate = { [weak self] selectedText in
                self?.onTranslate?(selectedText)
            }
            pageVC.onAskAI = { [weak self] selectedText in
                self?.onAskAI?(selectedText)
            }
            pages[index] = pageVC
            return pageVC
        }

        /// 高亮集合的指纹。变了才需要让缓存页重画底色。
        private func highlightSignature() -> String {
            viewModel.highlights.map { "\($0.id.uuidString):\($0.colorRaw)" }.joined(separator: ",")
        }

        /// 上下文尚未建立时的兜底内衬，与 ReaderSettings 默认值一致。
        private static let defaultInsets = UIEdgeInsets(top: 36, left: 28, bottom: 36, right: 28)

        private func trimCache(around index: Int) {
            for key in pages.keys where abs(key - index) > 4 {
                pages.removeValue(forKey: key)
            }
        }

        // MARK: - ReaderPagerDelegate

        func pager(_ pager: ReaderPagerController, pageFor index: Int) -> UIViewController? {
            page(for: index)
        }

        func pager(_ pager: ReaderPagerController, coverImageWith size: CGSize, scale: CGFloat) -> UIImage? {
            BookCoverArtwork.fullScreenCoverImage(for: viewModel.book, size: size, scale: scale)
        }

        func pager(
            _ pager: ReaderPagerController,
            snapshotImageFor index: Int,
            size: CGSize,
            scale: CGFloat
        ) -> UIImage? {
            guard let pageVC = page(for: index) as? ReaderPageVC else { return nil }
            let rect = CGRect(origin: .zero, size: size)
            if pageVC.view.bounds.size != size {
                pageVC.view.frame = rect
            }
            pageVC.view.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = true
            // 统一用标准 RGB 8-bit：宽色域/扩展范围位图 MTKTextureLoader 会拒绝。
            format.preferredRange = .standard
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            return renderer.image { context in
                // 直接渲染图层树：同步出图、不用等屏幕提交。drawHierarchy 每张要上百毫秒，
                // 入场动画会因此在静态页面上干等近一秒。
                pageVC.view.layer.render(in: context.cgContext)
            }
        }

        /// 手势翻页落定：落点是真页面，再由 pager 换回可交互的 ReaderPageVC。
        func pager(_ pager: ReaderPagerController, didSettleAt index: Int) {
            shownGlobalIndex = index
            viewModel.settle(globalIndex: index)
            trimCache(around: index)
        }

        /// 点脚注角标 → 跳到注释；点其他任何地方 → 切换悬浮菜单。
        /// 翻页**只**由滑动手势触发（此前左 30%/右 30% 点击会翻页，阅读时极易误触）。
        func pager(_ pager: ReaderPagerController, didTapPage page: UIViewController?, at point: CGPoint) {
            if let pageVC = page as? ReaderPageVC,
               let noteID = pageVC.noterefID(at: point) {
                if onNote?(noteID) == true { return }
                if viewModel.jump(toAnchor: noteID) { return }
            }
            onToggleChrome?()
        }
    }

    // MARK: - Page VC

    /// 单页：禁滚动的 UITextView，只承载排版好的 attributed text。
    /// 内衬必须与分页时的 `PaginationContext.resolvedInsets` 完全一致 ——
    /// 分页按它算换行宽度，这里按它摆文字，差一点就会换行错位。
    @MainActor
    final class ReaderPageVC: UIViewController, UITextViewDelegate {
        private let textView = UITextView()
        /// 章首页的章标题与它左侧的竖线；只有章节第一页会显示。
        private let titleLabel = UILabel()
        private let titleRule = UIView()
        /// 引文块左侧的竖线；一页可能有多段引文，一次画完。
        private let quoteRules = QuoteRuleView()
        private var theme: ReaderTheme
        private let insets: UIEdgeInsets

        /// 用户选了字并挑了一个高亮颜色。参数：**章内** canonical 区间、选中原文、颜色。
        var onHighlight: (@MainActor (NSRange, String, HighlightColor) -> Void)?
        /// 用户点了「翻译」。参数：选中的词 / 短语原文。
        var onTranslate: (@MainActor (String) -> Void)?
        /// 用户点了「问 AI」。参数：选中的整句原文。
        var onAskAI: (@MainActor (String) -> Void)?

        /// 本页在所属章节 canonical 空间中的区间；选中的区域要加上这个偏移才是章内区间。
        private var pageRange = NSRange(location: 0, length: 0)
        /// 本页的章标题（仅章节第一页有）。高度由分页端量好，这里只照着摆。
        private var header: PageHeader?
        /// 选区稳定后用来扩句并补弹编辑菜单的任务与 `UIEditMenuInteraction`。
        private var selectionMenuTask: Task<Void, Never>?
        private var isExpandingSelection = false
        private var selectionMenuDelegate: SelectionEditMenuDelegate?
        private var selectionMenuInteraction: UIEditMenuInteraction?

        init(theme: ReaderTheme, insets: UIEdgeInsets = UIEdgeInsets(top: 36, left: 28, bottom: 36, right: 28)) {
            self.theme = theme
            self.insets = insets
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) {
            self.theme = .original
            self.insets = UIEdgeInsets(top: 36, left: 28, bottom: 36, right: 28)
            super.init(coder: coder)
        }

        override func loadView() {
            // 选择菜单 / 放大镜的明暗跟随阅读主题，而不是 App 外观。
            overrideUserInterfaceStyle = theme.isDark ? .dark : .light
            textView.isEditable = false
            // 可选中才能长按选字做高亮。滚动仍禁用：翻页交给 UIPageViewController。
            textView.isSelectable = true
            textView.isScrollEnabled = false
            // 页面是整屏纸页，内衬由分页上下文精确给出；不让 UIKit 按安全区自动加 contentInset，
            // 否则 chrome 显隐改变安全区时正文会被顶偏一行。
            textView.contentInsetAdjustmentBehavior = .never
            textView.delegate = self
            textView.backgroundColor = UIColor(theme.backgroundColor)
            // 文字颜色由 NSAttributedString 携带的主题色/强调色控制。
            textView.textContainerInset = insets
            textView.textContainer.lineFragmentPadding = 0

            // 标题与竖线挂成正文视图的子视图：位置靠 textContainerInset 让出来的那一块，
            // 不参与文字排版，也就不影响换行。
            titleLabel.numberOfLines = 0
            titleLabel.isUserInteractionEnabled = false
            titleLabel.isHidden = true
            titleRule.isUserInteractionEnabled = false
            titleRule.isHidden = true
            quoteRules.isUserInteractionEnabled = false
            // 这个视图只画几根竖线，其余像素必须透出底下正文视图的背景色。
            // 一旦它是 opaque，没画到的像素会被渲染成黑 —— 整页变黑底。
            quoteRules.isOpaque = false
            quoteRules.backgroundColor = .clear
            quoteRules.frame = textView.bounds
            quoteRules.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            textView.addSubview(quoteRules)
            textView.addSubview(titleRule)
            textView.addSubview(titleLabel)
            view = textView
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            quoteRules.color = ChapterPager.quoteRuleColor(for: theme)
            quoteRules.backgroundFillColor = ChapterPager.quoteBackgroundColor(for: theme)
            quoteRules.markerColor = ChapterPager.listMarkerColor(for: theme)
            applyDecorations()
            guard let header else { return }
            // 竖线从标题首行顶端画到末行底端，宽度与槽宽都取自分页端。
            titleRule.frame = CGRect(
                x: insets.left,
                y: insets.top,
                width: header.ruleWidth,
                height: header.titleHeight
            )
            titleLabel.frame = CGRect(
                x: insets.left + header.ruleGutter,
                y: insets.top,
                width: max(0, view.bounds.width - insets.left - insets.right - header.ruleGutter),
                height: header.titleHeight
            )
        }

        /// 页内装饰：引文竖线与淡底色、列表项标记。
        ///
        /// 几何直接取 `textView.selectionRects` —— 它和上屏文字走同一套 TextKit 2 布局。
        /// 以前用 TextKit 1 的 `NSLayoutManager` 重排一遍；图文混排页的段间距在两套引擎下
        /// 会累计出十几 pt 偏差，引文竖线和列表符号会整体飘到文字上方。
        private func applyDecorations() {
            let text = textView.attributedText ?? NSAttributedString()
            let fullRange = NSRange(location: 0, length: text.length)
            guard fullRange.length > 0 else {
                quoteRules.rects = []
                quoteRules.backgroundRects = []
                quoteRules.listMarkers = []
                return
            }

            var hasQuote = false
            var hasListMarker = false
            text.enumerateAttributes(in: fullRange, options: []) { attributes, _, stop in
                if attributes[.tomeetQuote] != nil { hasQuote = true }
                if attributes[.tomeetListMarker] != nil { hasListMarker = true }
                if hasQuote && hasListMarker { stop.pointee = true }
            }
            guard hasQuote || hasListMarker else {
                quoteRules.rects = []
                quoteRules.backgroundRects = []
                quoteRules.listMarkers = []
                return
            }

            let pageInsets = textView.textContainerInset
            let contentWidth = max(1, view.bounds.width - pageInsets.left - pageInsets.right)

            var ruleRects: [CGRect] = []
            var backgroundRects: [CGRect] = []
            if hasQuote {
                text.enumerateAttribute(.tomeetQuote, in: fullRange) { value, range, _ in
                    guard value != nil else { return }
                    let rects = selectionRects(for: range)
                    guard let top = rects.map(\.minY).min(),
                          let bottom = rects.map(\.maxY).max()
                    else { return }
                    ruleRects.append(CGRect(
                        x: pageInsets.left + ChapterPager.quoteRuleInset,
                        y: top,
                        width: ChapterPager.quoteRuleWidth,
                        height: bottom - top
                    ))
                    let verticalPadding = ChapterPager.quoteBackgroundVerticalPadding
                    backgroundRects.append(CGRect(
                        x: pageInsets.left + ChapterPager.quoteBackgroundInset,
                        y: top - verticalPadding,
                        width: max(0, contentWidth - ChapterPager.quoteBackgroundInset * 2),
                        height: (bottom - top) + verticalPadding * 2
                    ))
                }
            }

            var markers: [QuoteRuleView.ListMarker] = []
            if hasListMarker {
                text.enumerateAttribute(.tomeetListMarker, in: fullRange) { value, range, _ in
                    guard let marker = value as? String, !marker.isEmpty, range.length > 0 else { return }
                    guard let firstRect = selectionRects(for: range).first else { return }
                    let attributes = text.attributes(at: range.location, effectiveRange: nil)
                    guard let font = attributes[.font] as? UIFont else { return }
                    // 选区矩形比行片段上下各多约 1pt；减掉后得到真实基线，与正文基线对齐。
                    let baselineY = firstRect.maxY + font.descender - 1
                    let isBullet = marker == "•" || marker == "◦"
                    if isBullet {
                        let radius = font.pointSize * 0.10
                        markers.append(QuoteRuleView.ListMarker(
                            text: marker,
                            font: font,
                            origin: CGPoint(
                                x: firstRect.minX - ChapterPager.listMarkerGap - radius,
                                y: baselineY - font.pointSize * 0.34
                            ),
                            isBullet: true,
                            radius: radius
                        ))
                    } else {
                        let size = (marker as NSString).size(withAttributes: [.font: font])
                        markers.append(QuoteRuleView.ListMarker(
                            text: marker,
                            font: font,
                            origin: CGPoint(
                                x: firstRect.minX - ChapterPager.listMarkerGap - size.width,
                                y: baselineY - font.ascender
                            ),
                            isBullet: false,
                            radius: .zero
                        ))
                    }
                }
            }

            quoteRules.rects = ruleRects
            quoteRules.backgroundRects = backgroundRects
            quoteRules.listMarkers = markers
        }

        /// 字符区间在**实际屏幕布局**里的逐行矩形（textView 坐标系）。
        private func selectionRects(for range: NSRange) -> [CGRect] {
            guard range.location != NSNotFound, range.length > 0,
                  let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
                  let end = textView.position(from: start, offset: range.length),
                  let textRange = textView.textRange(from: start, to: end)
            else { return [] }
            return textView.selectionRects(for: textRange)
                .map(\.rect)
                .filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
        }

        #if DEBUG
        // MARK: 截图验证钩子（仅 DEBUG）

        private var didRunSnapshotHook = false
        private var snapshotEditMenuDelegate: SelectionEditMenuDelegate?
        private var snapshotEditMenuInteraction: UIEditMenuInteraction?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            runSnapshotHookIfNeeded()
        }

        private func runSnapshotHookIfNeeded() {
            guard !didRunSnapshotHook else { return }
            didRunSnapshotHook = true
            let args = ProcessInfo.processInfo.arguments
            let wantsMenu = args.contains("--ui-snapshot-selection-menu")
            let wantsPalette = args.contains("--ui-snapshot-highlight-palette")
            let wantsTranslate = args.contains("--ui-snapshot-translate")
            let wantsAskAI = args.contains("--ui-snapshot-ask-ai")
            guard wantsMenu || wantsPalette || wantsTranslate || wantsAskAI else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2.5))
                guard let self, let sentence = self.firstSelectableSentence() else { return }
                self.textView.becomeFirstResponder()
                if wantsMenu {
                    // 走真实划词路径：只选中一个词，由选区稳定逻辑扩句并自动 present 菜单。
                    self.textView.selectedRange = sentence.triggerRange
                    self.textViewDidChangeSelection(self.textView)
                    return
                }
                self.textView.selectedRange = sentence.range
                if wantsTranslate {
                    self.onTranslate?(sentence.text)
                    self.clearSelection()
                    return
                }
                if wantsAskAI {
                    self.onAskAI?(sentence.text)
                    self.clearSelection()
                    return
                }
                // 调色板由截图钩子手动 present，别让自动选区菜单延迟后盖上来。
                self.selectionMenuTask?.cancel()
                self.selectionMenuTask = nil
                let delegate = SelectionEditMenuDelegate()
                let targetRange = sentence.range
                delegate.rangeProvider = { targetRange }
                delegate.menuBuilder = { [weak self] range in
                    guard let self else { return nil }
                    let selected = (self.textView.text as NSString).substring(with: range)
                    let chapterRange = NSRange(
                        location: self.pageRange.location + range.location,
                        length: range.length
                    )
                    let actions = self.highlightColorActions(selected: selected, chapterRange: chapterRange)
                    return UIMenu(title: String(localized: "Highlight"), children: actions)
                }
                delegate.targetRectBuilder = { [weak self] range in
                    self?.menuTargetRect(for: range) ?? .null
                }
                self.snapshotEditMenuDelegate = delegate
                let interaction = UIEditMenuInteraction(delegate: delegate)
                self.textView.addInteraction(interaction)
                self.snapshotEditMenuInteraction = interaction
                let rect = self.menuTargetRect(for: sentence.range)
                interaction.presentEditMenu(with: UIEditMenuConfiguration(
                    identifier: nil,
                    sourcePoint: CGPoint(x: rect.midX, y: rect.midY)
                ))
            }
        }

        /// 截图验证用：找到第一句可演示的完整句子（英文优先，找不到再取中文句）。
        /// `triggerRange` 是用户原始点中的词，`range` 是扩句后的整句。
        private func firstSelectableSentence() -> (range: NSRange, triggerRange: NSRange, text: String)? {
            let string = textView.text ?? ""
            let ns = string as NSString
            let full = NSRange(location: 0, length: ns.length)
            guard full.length > 0 else { return nil }

            func sentence(around match: NSRange) -> (range: NSRange, triggerRange: NSRange, text: String) {
                let range = ReaderSentenceRange.expanded(match, in: string)
                return (range, match, ns.substring(with: range))
            }

            if let regex = try? NSRegularExpression(pattern: "[A-Za-z]{4,12}") {
                var fallback: (range: NSRange, triggerRange: NSRange, text: String)?
                for match in regex.matches(in: string, range: full) {
                    let word = ns.substring(with: match.range)
                    if word == word.uppercased() { continue }
                    let expanded = sentence(around: match.range)
                    if word.first?.isLowercase == true { return expanded }
                    if fallback == nil { fallback = expanded }
                }
                if let fallback { return fallback }
            }
            // 中文书没有拉丁单词：用第一段连续汉字定位到它所在的整句。
            if let regex = try? NSRegularExpression(pattern: "\\p{Han}{2,}") {
                for match in regex.matches(in: string, range: full) {
                    let expanded = sentence(around: match.range)
                    if !expanded.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return expanded
                    }
                }
            }
            return nil
        }
        #endif

        // MARK: 选字菜单

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isExpandingSelection else { return }
            guard textView.selectedRange.length > 0 else {
                selectionMenuTask?.cancel()
                selectionMenuTask = nil
                selectionMenuInteraction?.dismissMenu()
                return
            }
            scheduleSelectionMenuUpdate()
        }

        /// 长按选字后弹出的菜单：一级放「翻译」「问 AI」与「标记」；「标记」点开才展开颜色调色板。
        ///
        /// 选区会扩展成完整一句话，让视觉选区与三个动作（翻译 / 问 AI / 高亮）用的是同一段文字。
        /// 但不能在这个回调里同步改 `selectedRange` —— 系统正在为当前选区弹出菜单，
        /// 改选区会把这次弹出取消掉（表现为选完不弹、再点一下才弹）。
        /// 扩句与补弹放到选区稳定之后（`textViewDidChangeSelection` → `scheduleSelectionMenuUpdate`）。
        func textView(
            _ textView: UITextView,
            editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard range.length > 0 else { return nil }
            if ReaderSentenceRange.expanded(range, in: textView.text ?? "") != range {
                scheduleSelectionMenuUpdate()
            }
            return selectionMenu(for: range, in: textView)
        }

        /// 选区停顿一小会儿（拖动选区手柄时不断重置）后扩成整句并重新 present 菜单。
        private func scheduleSelectionMenuUpdate() {
            selectionMenuTask?.cancel()
            selectionMenuTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                self.selectionMenuTask = nil
                self.stabilizeSelectionAndPresentMenu()
            }
        }

        private func stabilizeSelectionAndPresentMenu() {
            let current = textView.selectedRange
            guard current.length > 0 else { return }
            let expanded = ReaderSentenceRange.expanded(current, in: textView.text ?? "")
            if expanded != current {
                isExpandingSelection = true
                textView.selectedRange = expanded
                isExpandingSelection = false
            }
            presentSelectionMenu(for: expanded)
        }

        private func presentSelectionMenu(for range: NSRange) {
            let rect = menuTargetRect(for: range)
            guard !rect.isNull else { return }
            let interaction = selectionMenuInteraction ?? makeSelectionMenuInteraction()
            interaction.presentEditMenu(with: UIEditMenuConfiguration(
                identifier: nil,
                sourcePoint: CGPoint(x: rect.midX, y: rect.midY)
            ))
        }

        private func makeSelectionMenuInteraction() -> UIEditMenuInteraction {
            let delegate = SelectionEditMenuDelegate()
            delegate.rangeProvider = { [weak self] in
                self?.textView.selectedRange ?? NSRange(location: 0, length: 0)
            }
            delegate.menuBuilder = { [weak self] range in
                guard let self else { return nil }
                return self.selectionMenu(for: range, in: self.textView)
            }
            delegate.targetRectBuilder = { [weak self] range in
                self?.menuTargetRect(for: range) ?? .null
            }
            let interaction = UIEditMenuInteraction(delegate: delegate)
            textView.addInteraction(interaction)
            selectionMenuDelegate = delegate
            selectionMenuInteraction = interaction
            return interaction
        }

        /// 菜单锚点矩形（textView 坐标）：选区逐行矩形的并集。
        private func menuTargetRect(for range: NSRange) -> CGRect {
            let rects = selectionRects(for: range)
            guard let first = rects.first else { return .null }
            return rects.dropFirst().reduce(first) { $0.union($1) }
        }

        /// 菜单动作载荷：选区扩成完整一句后的原文、去空白文本与章内区间。
        /// 翻译 / 问 AI / 高亮三个动作共用同一份载荷。
        func selectionPayload(for range: NSRange, in string: String) -> (text: String, trimmed: String, chapterRange: NSRange) {
            let selectedRange = ReaderSentenceRange.expanded(range, in: string)
            let text = (string as NSString).substring(with: selectedRange)
            let chapterRange = NSRange(
                location: pageRange.location + selectedRange.location,
                length: selectedRange.length
            )
            return (text, text.trimmingCharacters(in: .whitespacesAndNewlines), chapterRange)
        }

        /// 按整句范围构造菜单项：翻译 / 问 AI / 高亮调色板。
        private func selectionMenu(for range: NSRange, in textView: UITextView) -> UIMenu? {
            guard range.length > 0 else { return nil }
            let payload = selectionPayload(for: range, in: textView.text ?? "")
            let selected = payload.text
            let selectedForAction = payload.trimmed
            let chapterRange = payload.chapterRange
            let translateAction = UIAction(
                title: String(localized: "Translate"),
                image: UIImage(systemName: "translate")
            ) { [weak self] _ in
                guard let self else { return }
                self.clearSelection()
                if !selectedForAction.isEmpty {
                    self.onTranslate?(selectedForAction)
                }
            }
            let askAIAction = UIAction(
                title: String(localized: "Ask AI"),
                image: UIImage(systemName: "sparkles")
            ) { [weak self] _ in
                guard let self else { return }
                self.clearSelection()
                if !selectedForAction.isEmpty {
                    self.onAskAI?(selectedForAction)
                }
            }
            let colorActions = highlightColorActions(selected: selected, chapterRange: chapterRange)
            let highlightMenu = UIMenu(
                title: String(localized: "Highlight"),
                image: UIImage(systemName: "highlighter"),
                children: colorActions
            )
            return UIMenu(children: [translateAction, askAIAction, highlightMenu])
        }

        private func highlightColorActions(selected: String, chapterRange: NSRange) -> [UIAction] {
            HighlightColor.allCases.map { color in
                UIAction(title: color.displayName, image: Self.swatch(for: color)) { [weak self] _ in
                    self?.onHighlight?(chapterRange, selected, color)
                    self?.clearSelection()
                }
            }
        }

        private func clearSelection() {
            selectionMenuTask?.cancel()
            selectionMenuTask = nil
            selectionMenuInteraction?.dismissMenu()
            textView.selectedRange = NSRange(location: 0, length: 0)
        }

        /// 菜单里的小圆点，让颜色一眼可辨。
        private static func swatch(for color: HighlightColor) -> UIImage {
            let size = CGSize(width: 18, height: 18)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { context in
                context.cgContext.setFillColor(color.uiColor.withAlphaComponent(1).cgColor)
                context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
            }
        }

        func apply(theme newTheme: ReaderTheme) {
            let didChange = theme != newTheme
            theme = newTheme
            overrideUserInterfaceStyle = newTheme.isDark ? .dark : .light
            textView.backgroundColor = UIColor(newTheme.backgroundColor)
            titleRule.backgroundColor = UIColor(newTheme.accentColor)
            quoteRules.color = ChapterPager.quoteRuleColor(for: newTheme)
            quoteRules.backgroundFillColor = ChapterPager.quoteBackgroundColor(for: newTheme)
            quoteRules.markerColor = ChapterPager.listMarkerColor(for: newTheme)
            guard didChange else { return }
            // 只重上墨色：文字、标题仍是原来那份排版，不触发重新分页。
            if let attributed = textView.attributedText, attributed.length > 0 {
                textView.attributedText = ChapterPager.applyingTheme(newTheme, to: attributed)
            }
            if let title = titleLabel.attributedText, title.length > 0 {
                titleLabel.attributedText = ChapterPager.applyingTheme(newTheme, to: title)
            }
            view.setNeedsLayout()
        }

        func configure(text: TextPage, highlights: [Highlight] = []) {
            // 先把视图树逼出来：`loadView` 会重置标题与内衬的初值，
            // 若是被下面某一行间接触发，刚设好的状态就被它盖回去了。
            loadViewIfNeeded()
            pageRange = text.characterRange
            header = text.header
            // 章首页：正文整体下移标题占掉的那一块。高度是分页端量好的，这里不重算。
            var pageInsets = insets
            if let header {
                pageInsets.top += header.totalHeight
                titleLabel.attributedText = ChapterPager.applyingTheme(theme, to: header.text)
                titleRule.backgroundColor = UIColor(theme.accentColor)
            }
            textView.textContainerInset = pageInsets
            titleLabel.isHidden = header == nil
            titleRule.isHidden = header == nil
            view.setNeedsLayout()

            let attributed = ChapterPager.applyingTheme(theme, to: resolveImages(in: text.text))
            textView.attributedText = applyHighlights(highlights, to: attributed, pageRange: text.characterRange)
        }

        /// 正在选字（有选区）时不触发翻页手势，把拖动交给选字手柄。
        var hasActiveSelection: Bool {
            loadViewIfNeeded()
            return textView.selectedRange.length > 0
        }

        /// 把落在本页的高亮涂上底色。
        ///
        /// 高亮存的是**章内** canonical 偏移，页里的是本页区间，所以要平移：
        /// `页内偏移 = 章内偏移 - 本页在章内的起点`。
        private func applyHighlights(
            _ highlights: [Highlight],
            to attributed: NSAttributedString,
            pageRange: NSRange
        ) -> NSAttributedString {
            guard !highlights.isEmpty, attributed.length > 0 else { return attributed }
            let mutable = NSMutableAttributedString(attributedString: attributed)
            for highlight in highlights {
                let overlap = NSIntersectionRange(highlight.range, pageRange)
                guard overlap.length > 0 else { continue }
                let local = NSRange(
                    location: overlap.location - pageRange.location,
                    length: overlap.length
                )
                guard local.location >= 0, local.location + local.length <= mutable.length else { continue }
                mutable.addAttribute(.backgroundColor, value: highlight.color.uiColor, range: local)
                mutable.addAttribute(.tomeetHighlight, value: highlight.id.uuidString, range: local)
            }
            return mutable
        }

        /// 把待加载的图片附件换成真正解码好的位图。
        ///
        /// 只在**这一页上屏时**做 —— 分页阶段整本书的页都在内存里，
        /// 那时解码会把整本书的图一起拉进来。降采样到屏幕实际需要的大小。
        private func resolveImages(in attributed: NSAttributedString) -> NSAttributedString {
            guard attributed.length > 0 else { return attributed }
            let mutable = NSMutableAttributedString(attributedString: attributed)
            let fullRange = NSRange(location: 0, length: mutable.length)
            mutable.enumerateAttribute(.tomeetImage, in: fullRange) { value, range, _ in
                guard let payload = value as? BookImagePayload,
                      let attachment = mutable.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment
                else { return }
                let target = attachment.bounds.size
                let maxPixel = max(target.width, target.height) * (UIScreen.current?.scale ?? 2)
                attachment.image = BookImageLoader.image(
                    for: payload.ref,
                    baseURL: payload.baseURL,
                    maxPixelSize: maxPixel
                )
            }
            return mutable
        }

        /// 命中测试：`point` 用本页 view 的坐标系，返回该处的脚注锚点 id。
        ///
        /// 角标很小，指尖落点常在相邻字符上，所以命中点前后各容一个字符 ——
        /// Apple Books 的角标热区也是放宽的。
        func noterefID(at point: CGPoint) -> String? {
            guard let text = textView.attributedText, text.length > 0,
                  let range = textView.characterRange(at: point)
            else { return nil }
            let center = textView.offset(from: textView.beginningOfDocument, to: range.start)
            for offset in -2...2 {
                let index = center + offset
                guard index >= 0 && index < text.length else { continue }
                if let id = text.attribute(.tomeetNoteref, at: index, effectiveRange: nil) as? String {
                    return id
                }
            }
            return nil
        }
    }
}

/// Drives `UIEditMenuInteraction` for a text selection: builds the menu and target rect
/// from the current range provider. Used by the real selection flow and DEBUG snapshot hooks.
@MainActor
private final class SelectionEditMenuDelegate: NSObject, UIEditMenuInteractionDelegate {
    var rangeProvider: (() -> NSRange)?
    var menuBuilder: ((NSRange) -> UIMenu?)?
    var targetRectBuilder: ((NSRange) -> CGRect)?

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard let range = rangeProvider?() else { return nil }
        return menuBuilder?(range)
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        targetRectFor configuration: UIEditMenuConfiguration
    ) -> CGRect {
        guard let range = rangeProvider?() else { return .null }
        return targetRectBuilder?(range) ?? .null
    }
}

/// 引文左侧竖线、引文淡淡底色与列表项目符号。一页可能有零到多处，
/// 用一个视图一次画完，不为每处各建一个视图 —— 页视图是复用缓存的重对象。
@MainActor
final class QuoteRuleView: UIView {
    struct ListMarker {
        let text: String
        let font: UIFont
        /// 文本标记为绘制原点（左上角）；圆点标记为圆心。
        let origin: CGPoint
        let isBullet: Bool
        let radius: CGFloat
    }

    /// 竖线矩形（本视图坐标系）。
    var rects: [CGRect] = [] {
        didSet { if rects != oldValue { setNeedsDisplay() } }
    }
    var color: UIColor = .clear {
        didSet { if color != oldValue { setNeedsDisplay() } }
    }
    /// 引文整块淡底色矩形。
    var backgroundRects: [CGRect] = [] {
        didSet { if backgroundRects != oldValue { setNeedsDisplay() } }
    }
    var backgroundFillColor: UIColor = .clear {
        didSet { if backgroundFillColor != oldValue { setNeedsDisplay() } }
    }
    /// 列表项项目符号（画在悬挂缩进槽里，不占正文字符）。
    var listMarkers: [ListMarker] = [] {
        didSet { setNeedsDisplay() }
    }
    var markerColor: UIColor = .clear {
        didSet { if markerColor != oldValue { setNeedsDisplay() } }
    }

    override func draw(_ rect: CGRect) {
        if !backgroundRects.isEmpty {
            backgroundFillColor.setFill()
            for background in backgroundRects {
                UIBezierPath(rect: background).fill()
            }
        }
        if !rects.isEmpty {
            color.setFill()
            for rule in rects {
                UIBezierPath(rect: rule).fill()
            }
        }
        for marker in listMarkers {
            if marker.isBullet {
                markerColor.setFill()
                UIBezierPath(ovalIn: CGRect(
                    x: marker.origin.x - marker.radius,
                    y: marker.origin.y - marker.radius,
                    width: marker.radius * 2,
                    height: marker.radius * 2
                )).fill()
            } else {
                (marker.text as NSString).draw(
                    at: marker.origin,
                    withAttributes: [
                        .font: marker.font,
                        .foregroundColor: markerColor,
                    ]
                )
            }
        }
    }
}

// 点击分区翻页（TapZone）已移除：点击只切换悬浮菜单，翻页只由滑动触发。
