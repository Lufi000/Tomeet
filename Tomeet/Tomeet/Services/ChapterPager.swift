import Foundation
import SwiftUI
import UIKit

extension NSAttributedString.Key {
    /// 脚注角标携带的锚点 id。点击时用字符索引取它，再查 `BookDocument.anchors` 跳转。
    static let tomeetNoteref = NSAttributedString.Key("tomeetNoteref")
    /// 高亮区间携带的高亮 id（SwiftData `Highlight.id`），用于长按删除/改色。
    static let tomeetHighlight = NSAttributedString.Key("tomeetHighlight")
    /// 图片块的待加载载荷（`BookImagePayload`）。分页只挂引用，上屏才解码。
    static let tomeetImage = NSAttributedString.Key("tomeetImage")
    /// 引文区间标记：渲染端据此在缩进槽里画左侧竖线。
    static let tomeetQuote = NSAttributedString.Key("tomeetQuote")
    /// 列表项标记（`"1."` / `"•"`）：渲染端据此在缩进槽里画项目符号，不进入正文串。
    static let tomeetListMarker = NSAttributedString.Key("tomeetListMarker")
    /// 文字在主题里的角色（正文 / 引文 / 图注 / 强调）。换主题时据此重上墨色，不必重新分页。
    static let tomeetThemeRole = NSAttributedString.Key("tomeetThemeRole")
}

/// 一段文字在主题里的角色。分页时写进 `NSAttributedString`，渲染端只按角色上色。
enum ThemeTextRole: String, Sendable {
    case text
    case quote
    case caption
    case accent
}

/// 一页渲染内容：排版后的文本 + 该页在所属章节全文字符串中的绝对字符区间。
struct TextPage: Sendable {
    let text: NSAttributedString
    let characterRange: NSRange
    /// 章首页顶部的章标题；非首页为 nil。
    let header: PageHeader?
    /// 本页正文/装饰标题已经显示了章标题时，顶栏不再重复显示同一标题。
    let displaysChapterTitle: Bool

    init(
        text: NSAttributedString,
        characterRange: NSRange,
        header: PageHeader? = nil,
        displaysChapterTitle: Bool = false
    ) {
        self.text = text
        self.characterRange = characterRange
        self.header = header
        self.displaysChapterTitle = displaysChapterTitle
    }
}

extension TextPage {
    /// 只有一张图、没有正文的一页 —— 也就是 EPUB 里的封面 / 前置图版页。
    ///
    /// 认得出来是因为：首次打开一本书若落在这一页上，翻开动效底下露出来的**还是封面
    /// 本身**，看起来就像封面又盖了一层。判断要件是「有图」且「除了图没有别的字」——
    /// 只按「有图」判会误伤带插图的正文页（那种页误跳到下一页就是真丢内容）。
    ///
    /// 注意附件在字符串里占一个 U+FFFC，必须先剔掉再判断有没有字。
    var isImageOnly: Bool {
        let full = NSRange(location: 0, length: text.length)
        guard full.length > 0 else { return false }
        var hasImage = false
        text.enumerateAttribute(.tomeetImage, in: full) { value, _, stop in
            if value != nil {
                hasImage = true
                stop.pointee = true
            }
        }
        guard hasImage else { return false }
        let plain = text.string.replacingOccurrences(of: "\u{FFFC}", with: "")
        return plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 章首页顶部排好的章标题。
///
/// **标题不进 `TextPage.text`** —— 正文串必须与 `Chapter.plainText` 逐字对应，
/// 高亮、书签、阅读位置的字符偏移全靠这个对应关系换算。标题挂在页上，
/// 只占高度、不占字符：分页时从首页扣掉它的高度，渲染时按同一高度把正文下移。
///
/// 高度、线宽这些都由分页端量好传过来，渲染端照着摆 —— 不让两端各自算。
struct PageHeader: Sendable, Equatable {
    /// 已排好字体/字号/颜色/段落样式的标题本体。
    let text: NSAttributedString
    /// 标题文字块高度（左侧竖线按它画）。
    let titleHeight: CGFloat
    /// 标题区总高度（标题 + 与正文之间的留白）。渲染端按它把正文下移。
    let totalHeight: CGFloat
    /// 左侧竖线宽度。
    let ruleWidth: CGFloat
    /// 竖线槽宽度：线宽 + 线到文字的间距。
    let ruleGutter: CGFloat

    var title: String { text.string }
}

/// 一章的分页结果。
struct PaginatedChapter: Sendable {
    let chapterIndex: Int
    let pages: [TextPage]
}

/// 分页输入参数。pageSize 为**整屏**尺寸（旋转时重建）。
///
/// 页面本身顶到屏幕四边（Apple Books 的卷页效果），但正文不能压到灵动岛/Home 指示条，
/// 所以安全区作为**额外**内衬叠加在用户设置的边距之上，而不是缩掉 pageSize。
/// 分页与渲染必须用同一套内衬，否则文字会换行错位。
struct PaginationContext: Sendable, Equatable {
    var pageSize: CGSize
    var horizontalInset: CGFloat = 28
    var verticalInset: CGFloat = 36
    /// 屏幕安全区。由 View 层注入，叠加在 horizontalInset/verticalInset 之上。
    var safeAreaInsets: ContentInsets = .zero
    var fontSize: CGFloat = 17
    var lineSpacing: CGFloat = 8
    var paragraphSpacing: CGFloat = 12
    var firstLineIndent: CGFloat = 2.0
    var lineHeightMultiple: CGFloat = 1.55
    var theme: ReaderTheme = .original

    /// 正文实际可排版的矩形边距：用户边距 + 安全区。
    var resolvedInsets: ContentInsets {
        ContentInsets(
            top: verticalInset + safeAreaInsets.top,
            leading: horizontalInset + safeAreaInsets.leading,
            bottom: verticalInset + safeAreaInsets.bottom,
            trailing: horizontalInset + safeAreaInsets.trailing
        )
    }
}

/// 与 SwiftUI 解耦的四边内衬（`Sendable`，可在后台分页线程传递）。
struct ContentInsets: Sendable, Equatable {
    var top: CGFloat = 0
    var leading: CGFloat = 0
    var bottom: CGFloat = 0
    var trailing: CGFloat = 0

    static let zero = ContentInsets()

    init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    init(_ insets: UIEdgeInsets) {
        self.init(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }

    var uiEdgeInsets: UIEdgeInsets {
        UIEdgeInsets(top: top, left: leading, bottom: bottom, right: trailing)
    }
}

/// TextKit 章节优先分页：每章从新页开始，章节绝不跨页。
/// `nonisolated`：纯计算，可在后台线程整书分页。
enum ChapterPager {
    /// dc:language 前缀为 en 时用衬线字体（Apple Books 惯例）；CJK 与未知语言使用系统默认（PingFang SC/TC）。
    static nonisolated func isCJKLanguage(_ language: String?) -> Bool {
        guard let language = language?.lowercased() else { return false }
        return language.hasPrefix("zh") || language.hasPrefix("ja") || language.hasPrefix("ko")
    }

    static nonisolated func isSerifLanguage(_ language: String?) -> Bool {
        language?.lowercased().hasPrefix("en") == true
    }

    /// 上下页边距的**下限**：浮层（顶栏章名、底部按钮行）要落在这条边距里。
    ///
    /// 浮层是浮在正文之上的，正文排到哪里它就可能压到哪里：顶栏压住首行、按钮压住末行，
    /// 两行字叠印在一起谁都读不出来。所以正文必须给浮层让出这条带宽 ——
    /// 分页按它保留边距，浮层按它布局，两边同一个数，谁也不用猜。
    /// 用户把边距调得比它还小时，以它为准（宁可少排一点，也不能压字）。
    static let minimumVerticalMargin: CGFloat = 44

    static nonisolated func fontDescriptor(for language: String?) -> UIFontDescriptor {
        let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body)
        guard !isCJKLanguage(language), isSerifLanguage(language), let serif = descriptor.withDesign(.serif) else {
            return descriptor
        }
        return serif
    }

    static nonisolated func paginate(book: BookDocument, context: PaginationContext) -> [PaginatedChapter] {
        book.chapters.enumerated().map { index, chapter in
            PaginatedChapter(
                chapterIndex: index,
                pages: paginate(
                    chapter: chapter,
                    language: book.language,
                    baseURL: book.baseURL,
                    context: context
                )
            )
        }
    }

    private static nonisolated func uiColor(from color: Color) -> UIColor {
        UIColor(color)
    }

    /// 正文基准字体。章标题等派生字体都从这里出去，保证同源。
    private static nonisolated func baseFont(language: String?, size: CGFloat) -> UIFont {
        UIFont(descriptor: fontDescriptor(for: language), size: size)
    }

    // MARK: - 单章分页

    private static nonisolated func paginate(
        chapter: Chapter,
        language: String?,
        baseURL: URL?,
        context: PaginationContext
    ) -> [TextPage] {
        let attributed = makeAttributedText(chapter: chapter, language: language, baseURL: baseURL, context: context)
        let text = attributed.string as NSString
        guard text.length > 0 else { return [] }

        let textStorage = NSTextStorage(attributedString: attributed)
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let insets = context.resolvedInsets
        let contentSize = CGSize(
            width: max(1, context.pageSize.width - insets.leading - insets.trailing),
            height: max(1, context.pageSize.height - insets.top - insets.bottom)
        )
        let header = chapterHeader(chapter: chapter, language: language, context: context)
        let bodyStartsWithTitle = startsWithItsOwnTitle(
            chapter: chapter,
            title: chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        var pages: [TextPage] = []
        var nextCharacter = 0
        let totalLength = text.length

        while nextCharacter < totalLength {
            let isFirstPage = pages.isEmpty
            var pageHeader = isFirstPage ? header : nil
            var container = makeContainer(
                size: CGSize(width: contentSize.width, height: contentSize.height - (pageHeader?.totalHeight ?? 0))
            )
            layoutManager.addTextContainer(container)
            var glyphRange = layoutManager.glyphRange(for: container)

            // 首页被标题挤到一行都放不下时放弃标题：宁可这章首页没有大标题，
            // 也不能让空容器走到下面的 break —— 那会把整章剩下的文字全丢掉。
            if pageHeader != nil, glyphRange.length == 0 {
                pageHeader = nil
                layoutManager.removeTextContainer(at: layoutManager.textContainers.count - 1)
                container = makeContainer(size: contentSize)
                layoutManager.addTextContainer(container)
                glyphRange = layoutManager.glyphRange(for: container)
            }

            // 字形↔字符往返：确保页面不截断字符（复合字符/连字安全）
            let characterRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            guard characterRange.length > 0 else { break }  // 容器放不下任何内容：防死循环

            let pageAttributed = pageText(
                from: attributed,
                range: characterRange,
                startsMidParagraph: characterRange.location > 0
                    && text.character(at: characterRange.location - 1) != Self.newline
            )
            pages.append(TextPage(
                text: pageAttributed,
                characterRange: characterRange,
                header: pageHeader,
                displaysChapterTitle: isFirstPage && (pageHeader != nil || bodyStartsWithTitle)
            ))
            nextCharacter = characterRange.location + characterRange.length
        }
        return pages
    }

    private static let newline = unichar(0x0A)

    /// 裁出这一页的排版串，并修掉「页首被当成段落首行」的那个缩进。
    ///
    /// **分页和上屏在这里曾经算的不是同一条行宽。** 分页时整章是一个字符串，页首那一行前面
    /// 还有内容，TextKit 不把它当段落首行，不缩进；上屏时这一页是**独立字符串**，页首那行
    /// 就成了段落首行，被套上 `firstLineHeadIndent`（默认 2 字 = 34pt）。首行因此少排两个字，
    /// 多出来的字挤到下一行，页尾那一行就装不下被裁掉 —— 用户看到的「每翻一页末尾丢一点」。
    ///
    /// 修法：页首落在段落中段时，把本页第一段的首行缩进抹平成 `headIndent`
    /// （正文是 0，引文本来就是 28，标题是 0，都正好）。页首本来起新段时不改 —— 那时的缩进是对的。
    ///
    /// 代价：这类页会比分页时少排约两个字（分页按未缩进算的）。
    /// 宁可每页末尾空一点，也不能把字裁掉。
    private static nonisolated func pageText(
        from attributed: NSAttributedString,
        range: NSRange,
        startsMidParagraph: Bool
    ) -> NSAttributedString {
        let page = attributed.attributedSubstring(from: range)
        guard startsMidParagraph, page.length > 0 else { return page }

        let plain = page.string as NSString
        let breakIndex = plain.range(of: "\n").location
        let firstParagraphLength = breakIndex == NSNotFound ? page.length : breakIndex
        guard firstParagraphLength > 0 else { return page }

        let mutable = NSMutableAttributedString(attributedString: page)
        mutable.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: firstParagraphLength)) { value, subrange, _ in
            guard let style = value as? NSParagraphStyle,
                  style.firstLineHeadIndent != style.headIndent,
                  let adjusted = style.mutableCopy() as? NSMutableParagraphStyle
            else { return }
            // 必须拷贝：整章共用同一个 style 实例，原地改会污染全书。
            adjusted.firstLineHeadIndent = style.headIndent
            mutable.addAttribute(.paragraphStyle, value: adjusted, range: subrange)
        }
        return mutable
    }

    private static nonisolated func makeContainer(size: CGSize) -> NSTextContainer {
        let container = NSTextContainer(size: CGSize(width: max(1, size.width), height: max(1, size.height)))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        return container
    }

    // MARK: - 章标题

    // MARK: - 引文几何

    /// 引文正文相对正文左边距的额外缩进。
    static let quoteTextIndent: CGFloat = 28
    /// 引文竖线距正文左边距的偏移（竖线画在缩进槽的左端）。
    static let quoteRuleInset: CGFloat = 12
    /// 引文竖线宽度。比正文笔画更醒目，用来把整块引文与正文分开。
    static let quoteRuleWidth: CGFloat = 4
    /// 引文竖线透明度（配合强调色绘制）。
    static let quoteRuleOpacity: CGFloat = 0.85
    /// 引文字号相对正文小多少 pt。
    private static let quoteFontSizeDelta: CGFloat = 2
    /// 引文墨色透明度（浅色主题，满足正文对比度 ≥ 4.5:1）。
    static let quoteInkOpacity: CGFloat = 0.65
    /// 深色主题下引文墨色再弱一档（对比度仍 ≥ 5.3:1），让引文与正文的层次更明确。
    static func quoteInkOpacity(for theme: ReaderTheme) -> CGFloat {
        theme.isDark ? 0.58 : quoteInkOpacity
    }
    /// 引文整块淡底色的透明度（浅色主题；深色主题取 0.10）。
    static let quoteBackgroundOpacity: CGFloat = 0.08
    /// 引文底色相对正文左右边距的内缩。
    static let quoteBackgroundInset: CGFloat = 4
    /// 引文底色在文字上下各延伸的留白。
    static let quoteBackgroundVerticalPadding: CGFloat = 4

    /// 引文左侧竖线颜色：用主题强调色，深浅主题下都比正文墨色更醒目。
    static func quoteRuleColor(for theme: ReaderTheme) -> UIColor {
        uiColor(from: theme.accentColor).withAlphaComponent(quoteRuleOpacity)
    }

    /// 引文块淡底色。整块底色比单纯调浅文字更容易让人一眼认出「这是引文」。
    static func quoteBackgroundColor(for theme: ReaderTheme) -> UIColor {
        uiColor(from: theme.accentColor).withAlphaComponent(theme.isDark ? 0.10 : quoteBackgroundOpacity)
    }

    // MARK: - 图注 / 列表几何

    /// 图注字号相对正文的倍数。
    static let captionFontScale: CGFloat = 0.82
    /// 图注墨色透明度（比正文弱一档，但仍满足 WCAG 4.5:1）。
    static let captionInkOpacity: CGFloat = 0.70
    /// 图片与紧随其后的图注之间的间距。
    static let captionImageGap: CGFloat = 4
    /// 列表项正文的基准缩进；每嵌套一层再增加 `listLevelIndent`。
    static let listTextIndent: CGFloat = 24
    static let listLevelIndent: CGFloat = 18
    /// 列表标记右缘到列表文字左缘的间距。
    static let listMarkerGap: CGFloat = 6
    static let listMarkerOpacity: CGFloat = 0.9

    static func captionColor(for theme: ReaderTheme) -> UIColor {
        uiColor(from: theme.textColor).withAlphaComponent(captionInkOpacity)
    }

    static func listMarkerColor(for theme: ReaderTheme) -> UIColor {
        uiColor(from: theme.accentColor).withAlphaComponent(listMarkerOpacity)
    }

    // MARK: - 标题层级

    /// h1–h6 相对正文的字号增量。步进拉开到 8/5/3/1/0/-1pt，层级不再糊成一片。
    private static let headingSizeDeltas: [CGFloat] = [8, 5, 3, 1, 0, -1]
    /// h1–h6 段前间距相对 `paragraphSpacing` 的倍数。
    private static let headingSpacingBeforeScales: [CGFloat] = [1.8, 1.5, 1.25, 1.1, 1.0, 1.0]

    private static func headingPointSize(level: Int, baseSize: CGFloat) -> CGFloat {
        let index = min(max(level, 1), headingSizeDeltas.count) - 1
        return max(1, baseSize + headingSizeDeltas[index])
    }

    /// 章标题字号相对正文字号的倍数。跟正文同源派生，用户改字号时标题跟着变。
    private static let chapterTitleScale: CGFloat = 1.5
    /// 左侧竖线宽度。
    private static let chapterTitleRuleWidth: CGFloat = 3
    /// 竖线槽宽度：线宽 + 线到文字的间距。
    private static let chapterTitleRuleGutter: CGFloat = 12

    /// 章节首页的章标题；这章不排标题时返回 nil。
    private static nonisolated func chapterHeader(
        chapter: Chapter,
        language: String?,
        context: PaginationContext
    ) -> PageHeader? {
        let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !startsWithItsOwnTitle(chapter: chapter, title: title) else { return nil }

        let insets = context.resolvedInsets
        let contentWidth = max(1, context.pageSize.width - insets.leading - insets.trailing)
        let font = emphasized(
            baseFont(language: language, size: context.fontSize * chapterTitleScale),
            .bold,
            isCJK: isCJKLanguage(language)
        )
        let attributed = NSAttributedString(string: title, attributes: [
            .font: font,
            .paragraphStyle: paragraphStyle(
                lineSpacing: context.lineSpacing,
                lineHeightMultiple: context.lineHeightMultiple,
                paragraphSpacing: 0
            ),
            .foregroundColor: uiColor(from: context.theme.accentColor),
            .tomeetThemeRole: ThemeTextRole.accent.rawValue as NSString,
        ])

        // 量一次高度给渲染端用。渲染端不重算 —— 两端各自量必然出现 ±1pt 的差，
        // 那正是「翻页吞字」那个 bug 的成因。
        let textHeight = ceil(attributed.boundingRect(
            with: CGSize(
                width: max(1, contentWidth - chapterTitleRuleGutter),
                height: .greatestFiniteMagnitude
            ),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        ).height)

        return PageHeader(
            text: attributed,
            titleHeight: textHeight,
            totalHeight: textHeight + context.paragraphSpacing * 2,
            ruleWidth: chapterTitleRuleWidth,
            ruleGutter: chapterTitleRuleGutter
        )
    }

    /// 章首正文已经重复写了本章标题时，不再另排装饰性大标题 —— 否则同一行字出现两次。
    ///
    /// 真目录拿不到时，解析器会拿章内首个 heading 当目录标题的回退，这类书很常见。
    /// 有些书把章节名放在普通 `<p>`/`<div>` 里而不是 `<h1>`，所以首块不必是 heading；
    /// 目录标题常带年份/卷次（「3 我的低谷（1979—1982年）」）而章内 h1 只写主标题，
    /// 所以标题块互相包含也算同一行；但要够长才比，避免「1」这种短标题误判。
    ///
    /// 只隐藏 `PageHeader`，**不动正文块** —— 标题文字仍留在 `Chapter.plainText` 里，
    /// 高亮/书签/阅读位置的字符偏移一个都不变。
    private static nonisolated func startsWithItsOwnTitle(chapter: Chapter, title: String) -> Bool {
        let normalizedTitle = normalizeTitle(title)
        guard !normalizedTitle.isEmpty,
              let first = chapter.blocks.first(where: {
                  !$0.isImage && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              })
        else { return false }
        let blockText = normalizeTitle(first.text)
        guard !blockText.isEmpty else { return false }
        if blockText == normalizedTitle { return true }
        guard case .heading = first else { return false }
        let shorter = blockText.count <= normalizedTitle.count ? blockText : normalizedTitle
        let longer = blockText.count <= normalizedTitle.count ? normalizedTitle : blockText
        return shorter.count >= 4 && longer.contains(shorter)
    }

    /// 标题比对前折叠空白并忽略大小写，避免「第一章　复杂性是什么」与
    /// 「第一章 复杂性是什么」这种排版差异让去重失效。
    private static nonisolated func normalizeTitle(_ text: String) -> String {
        text.lowercased().unicodeScalars
            .filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
            .map(String.init)
            .joined()
    }

    // MARK: - 排版文本

    /// 把插图缩放到能放进一页。
    ///
    /// **上限是硬约束**：比正文容器还高的图会撑不进任何一行，TextKit 在该容器上返回空
    /// glyph range，分页循环据此 break —— 整章后半部分会被静默丢掉。
    private static nonisolated func fittedImageSize(
        pixelSize: CGSize,
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> CGSize {
        guard pixelSize.width > 0, pixelSize.height > 0, maxWidth > 0, maxHeight > 0 else { return .zero }
        let scale = min(1, min(maxWidth / pixelSize.width, maxHeight / pixelSize.height))
        return CGSize(width: (pixelSize.width * scale).rounded(), height: (pixelSize.height * scale).rounded())
    }

    private static nonisolated func makeAttributedText(
        chapter: Chapter,
        language: String?,
        baseURL: URL?,
        context: PaginationContext
    ) -> NSAttributedString {
        let baseFont = baseFont(language: language, size: context.fontSize)
        let isCJK = isCJKLanguage(language)
        let textColor = uiColor(from: context.theme.textColor)
        let accentColor = uiColor(from: context.theme.accentColor)
        let noteFont = UIFont(descriptor: baseFont.fontDescriptor, size: context.fontSize * 0.65)
        let insets = context.resolvedInsets

        let bodyStyle = paragraphStyle(
            lineSpacing: context.lineSpacing,
            lineHeightMultiple: context.lineHeightMultiple,
            paragraphSpacing: context.paragraphSpacing,
            firstLineIndent: context.fontSize * context.firstLineIndent
        )
        let headingStyles: [NSMutableParagraphStyle] = (1...6).map { level in
            paragraphStyle(
                lineSpacing: context.lineSpacing,
                lineHeightMultiple: context.lineHeightMultiple,
                paragraphSpacing: context.paragraphSpacing * 0.8,
                paragraphSpacingBefore: context.paragraphSpacing * Self.headingSpacingBeforeScales[level - 1]
            )
        }
        let quoteStyle = paragraphStyle(
            lineSpacing: context.lineSpacing,
            lineHeightMultiple: context.lineHeightMultiple,
            paragraphSpacing: context.paragraphSpacing * 1.25,
            paragraphSpacingBefore: context.paragraphSpacing * 0.5,
            indent: Self.quoteTextIndent
        )
        let captionStyle = paragraphStyle(
            lineSpacing: max(2, context.lineSpacing * 0.75),
            lineHeightMultiple: context.lineHeightMultiple,
            paragraphSpacing: context.paragraphSpacing * 1.25
        )

        // 引文比正文低一档：字号小 2pt、墨色更浅、左缩进 + 强调色竖线 + 整块淡底色。
        // 中文书原来只有 16pt 缩进，深色主题下更是一眼扫过去和正文没区别。
        let quoteFontSize = max(1, context.fontSize - Self.quoteFontSizeDelta)
        let quoteFont: UIFont
        if isCJK {
            quoteFont = UIFont(descriptor: baseFont.fontDescriptor, size: quoteFontSize)
        } else {
            quoteFont = emphasized(
                UIFont(descriptor: baseFont.fontDescriptor, size: quoteFontSize),
                .italic,
                isCJK: false
            )
        }
        let quoteColor = textColor.withAlphaComponent(Self.quoteInkOpacity(for: context.theme))

        let captionFontSize = max(1, context.fontSize * Self.captionFontScale)
        let captionFont = UIFont(descriptor: baseFont.fontDescriptor, size: captionFontSize)
        let captionColor = Self.captionColor(for: context.theme)

        let result = NSMutableAttributedString()

        // 块之间用 "\n" 连接 —— 必须与 Chapter.plainText 完全一致，
        // 否则分页给出的 NSRange 无法映射回 canonical 偏移（高亮锚点会整体错位）。
        for (index, block) in chapter.blocks.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(string: "\n"))
            }
            switch block {
            case let .heading(level, runs):
                let size = Self.headingPointSize(level: level, baseSize: context.fontSize)
                let headingFont = emphasized(
                    UIFont(descriptor: baseFont.fontDescriptor, size: size),
                    .bold,
                    isCJK: isCJK
                )
                let color = level >= 2 ? accentColor : textColor
                let style = headingStyles[min(max(level, 1), 6) - 1]
                append(runs, to: result, font: headingFont, style: style,
                       color: color, accentColor: accentColor, noteFont: noteFont, isCJK: isCJK,
                       role: level >= 2 ? .accent : .text)

            case let .paragraph(runs):
                append(runs, to: result, font: baseFont, style: bodyStyle,
                       color: textColor, accentColor: accentColor, noteFont: noteFont, isCJK: isCJK,
                       role: .text)

            case let .quote(runs):
                append(runs, to: result, font: quoteFont, style: quoteStyle,
                       color: quoteColor, accentColor: accentColor, noteFont: noteFont, isCJK: isCJK,
                       isQuote: true, role: .quote)

            case let .caption(runs):
                append(runs, to: result, font: captionFont, style: captionStyle,
                       color: captionColor, accentColor: accentColor, noteFont: noteFont, isCJK: isCJK,
                       role: .caption)

            case let .listItem(runs, marker, level):
                let indent = Self.listTextIndent + CGFloat(level) * Self.listLevelIndent
                let listStyle = paragraphStyle(
                    lineSpacing: context.lineSpacing,
                    lineHeightMultiple: context.lineHeightMultiple,
                    paragraphSpacing: context.paragraphSpacing * 0.75,
                    indent: indent
                )
                append(runs, to: result, font: baseFont, style: listStyle,
                       color: textColor, accentColor: accentColor, noteFont: noteFont, isCJK: isCJK,
                       role: .text, listMarker: marker)

            case let .image(ref):
                let nextBlock = index + 1 < chapter.blocks.count ? chapter.blocks[index + 1] : nil
                let spacingAfter: CGFloat
                if case .caption = nextBlock {
                    spacingAfter = Self.captionImageGap
                } else {
                    spacingAfter = context.paragraphSpacing
                }
                let imageStyle = paragraphStyle(
                    lineSpacing: 0,
                    lineHeightMultiple: 1,
                    paragraphSpacing: spacingAfter,
                    paragraphSpacingBefore: context.paragraphSpacing * 0.75
                )
                imageStyle.alignment = .center
                result.append(imageAttachment(
                    ref,
                    baseURL: baseURL,
                    context: context,
                    insets: insets,
                    style: imageStyle
                ))
            }
        }
        resolveFallbackFonts(in: result)
        return result
    }

    // MARK: - 字体回退显式化

    /// 把「系统字体回退」提前算出来，显式写回属性里。**分页能不能和上屏对上，全看这一步。**
    ///
    /// 分页跑在 TextKit 1（`NSLayoutManager`）上，量行高用的是属性里**声明的字体**；
    /// 上屏的 UITextView（iOS 16+ 是 TextKit 2）按**真正落笔的字体**排行。中文正文声明的是
    /// 西文字体（New York / SF UI），真正画字形的是系统回退的中文字体 —— 两者行高不同：
    /// 实测每一行差约 1.7pt（39.4 vs 41.1），乘上十几行就是一整行。分页以为这页装得下，
    /// 上屏却装不下，容器把最后一行裁掉 —— 用户看到的就是「每翻一页末尾吞掉一截」。
    ///
    /// 显式写回后两边量到的是同一套字体，分页与上屏必然一致。西文书的字符声明字体自己就能画，
    /// 一个属性都不会改（拉丁文仍走 New York / SF UI，观感不变）；只有画不出的字
    /// （中文书的正文）会被钉死成实际落笔的那个字体。
    private static nonisolated func resolveFallbackFonts(in attributed: NSMutableAttributedString) {
        let text = attributed.string as NSString
        // 回退结果是 (声明字体, 字符) 的函数，而字符的重复率极高 —— 缓存后
        // 整本书只需要几千次 CoreText 调用，不是几十万次。
        var cache: [FallbackKey: UIFont] = [:]

        var index = 0
        while index < attributed.length {
            var declaredRange = NSRange(location: 0, length: 0)
            guard let declared = attributed.attribute(.font, at: index, effectiveRange: &declaredRange) as? UIFont else {
                // 图片附件的 U+FFFC 没有字体属性，跳过。
                index += 1
                continue
            }
            let runEnd = min(NSMaxRange(declaredRange), attributed.length)

            var cursor = index
            while cursor < runEnd {
                let spanStart = cursor
                let spanFont = resolvedFont(declared, at: cursor, in: text, cache: &cache)
                cursor += character(in: text, at: cursor).length

                // 同一种回退字体的连续字符合成一个区间写一次，避免把属性串打碎成逐字 run。
                while cursor < runEnd {
                    let next = resolvedFont(declared, at: cursor, in: text, cache: &cache)
                    guard next == spanFont else { break }
                    cursor += character(in: text, at: cursor).length
                }

                if spanFont != declared {
                    attributed.addAttribute(.font, value: spanFont, range: NSRange(location: spanStart, length: cursor - spanStart))
                }
            }
            index = runEnd
        }
    }

    /// 缓存键：同一个字体对同一个字符的回退结果是稳定的。
    private struct FallbackKey: Hashable {
        let font: UIFont
        let scalar: UInt32
    }

    private static nonisolated func resolvedFont(
        _ declared: UIFont,
        at index: Int,
        in text: NSString,
        cache: inout [FallbackKey: UIFont]
    ) -> UIFont {
        let (scalar, length) = character(in: text, at: index)
        let key = FallbackKey(font: declared, scalar: scalar)
        if let cached = cache[key] { return cached }
        let resolved = CTFontCreateForString(
            declared as CTFont,
            text,
            CFRange(location: index, length: length)
        ) as UIFont
        cache[key] = resolved
        return resolved
    }

    /// `index` 处的完整字符：标量值（做缓存键）+ 占用的 UTF-16 长度。代理对算一个字符 ——
    /// 拆开取回退字体的话，emoji 这种补充平面字符会被查成两个不相干的字体。
    private static nonisolated func character(in text: NSString, at index: Int) -> (scalar: UInt32, length: Int) {
        let unit = text.character(at: index)
        guard unit >= 0xD800, unit <= 0xDBFF, index + 1 < text.length else {
            return (UInt32(unit), 1)
        }
        let low = text.character(at: index + 1)
        guard low >= 0xDC00, low <= 0xDFFF else { return (UInt32(unit), 1) }
        let scalar = 0x10000 + (UInt32(unit - 0xD800) << 10) + UInt32(low - 0xDC00)
        return (scalar, 2)
    }

    /// 追加一组内联 run。脚注角标用强调色 + 上标渲染，但**文字本身不变**（长度守恒）。
    private static nonisolated func append(
        _ runs: [InlineRun],
        to result: NSMutableAttributedString,
        font: UIFont,
        style: NSParagraphStyle,
        color: UIColor,
        accentColor: UIColor,
        noteFont: UIFont,
        isCJK: Bool,
        isQuote: Bool = false,
        role: ThemeTextRole,
        listMarker: String? = nil
    ) {
        var isFirstRun = true
        for run in runs {
            guard !run.text.isEmpty else { continue }
            var attributes: [NSAttributedString.Key: Any] = [
                .paragraphStyle: style,
            ]
            if let noteID = run.noteID {
                // 上标角标：缩小字号 + 抬升基线 + 强调色，对齐 Apple Books。
                attributes[.font] = noteFont
                attributes[.foregroundColor] = accentColor
                attributes[.baselineOffset] = noteFont.pointSize * 0.45
                attributes[.tomeetNoteref] = noteID
                attributes[.tomeetThemeRole] = ThemeTextRole.accent.rawValue as NSString
            } else if run.isSuperscript {
                // 没有可点击锚点的 `<sup>`：照着上标排，但不挂脚注属性、不上强调色。
                attributes[.font] = noteFont
                attributes[.foregroundColor] = color
                attributes[.baselineOffset] = noteFont.pointSize * 0.45
                attributes[.tomeetThemeRole] = role.rawValue as NSString
            } else {
                attributes[.font] = emphasized(font, run.emphasis, isCJK: isCJK)
                attributes[.foregroundColor] = color
                attributes[.tomeetThemeRole] = role.rawValue as NSString
            }
            if isFirstRun, let listMarker {
                attributes[.tomeetListMarker] = listMarker
            }
            isFirstRun = false
            if isQuote {
                attributes[.tomeetQuote] = true
            }
            result.append(NSAttributedString(string: run.text, attributes: attributes))
        }
    }

    /// 按角色把已排版的文字重上当前主题的墨色（不改任何排版属性）。
    /// 换主题走这条路：只重上色，不重新解析/分页。
    static nonisolated func applyingTheme(
        _ theme: ReaderTheme,
        to attributed: NSAttributedString
    ) -> NSAttributedString {
        guard attributed.length > 0 else { return attributed }
        let mutable = NSMutableAttributedString(attributedString: attributed)
        let textColor = uiColor(from: theme.textColor)
        let quoteColor = textColor.withAlphaComponent(quoteInkOpacity(for: theme))
        let captionColor = captionColor(for: theme)
        let accentColor = uiColor(from: theme.accentColor)
        let fullRange = NSRange(location: 0, length: mutable.length)
        mutable.enumerateAttribute(.tomeetThemeRole, in: fullRange) { value, range, _ in
            guard let raw = value as? NSString,
                  let role = ThemeTextRole(rawValue: raw as String) else { return }
            let color: UIColor
            switch role {
            case .text: color = textColor
            case .quote: color = quoteColor
            case .caption: color = captionColor
            case .accent: color = accentColor
            }
            mutable.addAttribute(.foregroundColor, value: color, range: range)
        }
        return mutable
    }

    /// 按强调加载字体。CJK 字体没有真斜体，合成斜体会被系统拉斜、观感差，
    /// 所以 CJK 下不施加 italic（与引文块的既有处理一致），bold 照常。
    private static nonisolated func emphasized(
        _ base: UIFont,
        _ emphasis: InlineRun.Emphasis,
        isCJK: Bool
    ) -> UIFont {
        switch emphasis {
        case .none:
            return base
        case .bold:
            return withTraits(base, .traitBold)
        case .italic:
            return isCJK ? base : withTraits(base, .traitItalic)
        case .boldItalic:
            return isCJK ? withTraits(base, .traitBold) : withTraits(base, [.traitBold, .traitItalic])
        }
    }

    private static nonisolated func withTraits(
        _ base: UIFont,
        _ traits: UIFontDescriptor.SymbolicTraits
    ) -> UIFont {
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else { return base }
        return UIFont(descriptor: descriptor, size: 0)
    }

    /// 图片块 → 文本附件。
    ///
    /// **分页阶段不解码位图**：只读文件头拿像素尺寸来算排版，把 `ImageRef` 挂在附件上，
    /// 等这一页真正上屏时再由 `BookImageLoader` 降采样解码。
    /// 否则「分页整本书」会顺带把整本书的图都解码进内存。
    ///
    /// 拿不到尺寸时退化成一个同样占 U+FFFC 的空附件，长度仍与 `Block.text` 一致。
    private static nonisolated func imageAttachment(
        _ ref: ImageRef,
        baseURL: URL?,
        context: PaginationContext,
        insets: ContentInsets,
        style: NSParagraphStyle
    ) -> NSAttributedString {
        let maxWidth = max(1, context.pageSize.width - insets.leading - insets.trailing)
        // 留出余量：图片独占一行，还要容纳行距等，撑满整页高会让它挤不进任何容器。
        let maxHeight = max(1, (context.pageSize.height - insets.top - insets.bottom) * 0.85)

        let attachment = NSTextAttachment()
        attachment.accessibilityLabel = ref.alt
        if let pixelSize = BookImageLoader.pixelSize(of: ref, baseURL: baseURL) {
            attachment.bounds = CGRect(
                origin: .zero,
                size: fittedImageSize(pixelSize: pixelSize, maxWidth: maxWidth, maxHeight: maxHeight)
            )
        }

        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttribute(
            .paragraphStyle,
            value: style,
            range: NSRange(location: 0, length: result.length)
        )
        result.addAttribute(
            .tomeetImage,
            value: BookImagePayload(ref: ref, baseURL: baseURL),
            range: NSRange(location: 0, length: result.length)
        )
        return result
    }

    private static nonisolated func paragraphStyle(
        lineSpacing: CGFloat,
        lineHeightMultiple: CGFloat,
        paragraphSpacing: CGFloat,
        paragraphSpacingBefore: CGFloat = 0,
        firstLineIndent: CGFloat = 0,
        indent: CGFloat = 0
    ) -> NSMutableParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineHeightMultiple = lineHeightMultiple
        paragraph.paragraphSpacing = paragraphSpacing
        paragraph.paragraphSpacingBefore = paragraphSpacingBefore
        if firstLineIndent > 0 {
            paragraph.firstLineHeadIndent = firstLineIndent
        }
        if indent > 0 {
            paragraph.firstLineHeadIndent = indent
            paragraph.headIndent = indent
        }
        return paragraph
    }
}
