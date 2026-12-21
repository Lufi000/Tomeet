import Foundation

/// 抽取已解压 EPUB 目录（`META-INF/container.xml` → OPF → spine → XHTML）为 BookDocument。
///
/// 解析三样此前被丢掉的东西（bug.md 的角标/图片/目录问题都出在这里）：
/// - 内联强调 `<em>/<i>/<b>/<strong>` → `InlineRun.emphasis`
/// - 脚注角标 `<a epub:type="noteref">` → `InlineRun.noteID`
/// - 插图 `<img>` → `Block.image`
///
/// `nonisolated`：可在后台线程（Task.detached）运行；不持有 UI 状态。
enum EPUBParser {
    enum ParseError: LocalizedError {
        case invalidContainer(String)
        case invalidOPF(String)
        case missingSpine

        var errorDescription: String? {
            switch self {
            case let .invalidContainer(path):
                String(localized: "EPUB container.xml is missing or invalid: \(path)")
            case let .invalidOPF(path):
                String(localized: "EPUB OPF is missing or invalid: \(path)")
            case .missingSpine:
                String(localized: "EPUB spine is missing.")
            }
        }
    }

    static nonisolated func parseBook(at directoryURL: URL) throws -> BookDocument {
        // 1. container.xml → rootfile（EPUB3/EPUB2 布局统一入口）
        let containerURL = directoryURL.appendingPathComponent("META-INF/container.xml")
        let rootfilePath = try Self.rootfilePath(from: containerURL)
        let opfDir = directoryURL.appendingPathComponent(
            (rootfilePath as NSString).deletingLastPathComponent
        )
        let opfURL = opfDir.appendingPathComponent((rootfilePath as NSString).lastPathComponent)

        // 2. OPF：manifest id→href、spine 顺序、元数据
        let opf = try Self.package(from: opfURL)
        let hrefForID = Dictionary(uniqueKeysWithValues: opf.manifest.map { ($0.id, $0.href) })
        let orderedChapters: [(id: String, href: String)] = opf.spine.compactMap { idref in
            guard let href = hrefForID[idref] else { return nil }
            return (id: idref, href: href)
        }

        // 3. 真目录：EPUB3 nav 优先，EPUB2 回退 NCX。映射 href（去 fragment）→ 标题。
        let tocTitles = Self.tableOfContentsTitles(
            manifest: opf.manifest,
            spineTOCID: opf.spineTOCID,
            opfDir: opfDir
        )

        // 4. 逐章解析；畸形章跳过不中断
        var chapters: [Chapter] = []
        // 锚点原始位置先记 (章序, 块序, 块内偏移)，全部解析完再换算成 canonical 偏移。
        var rawAnchors: [(id: String, chapter: Int, block: Int, offset: Int)] = []

        for spineEntry in orderedChapters {
            let chapterURL = opfDir.appendingPathComponent(spineEntry.href)
            let fallbackTitle = (spineEntry.href as NSString).deletingPathExtension
            let tocTitle = tocTitles[Self.tocKey(spineEntry.href)]
            guard let parsed = Self.parseChapter(
                at: chapterURL,
                bookRoot: directoryURL,
                fallbackTitle: fallbackTitle,
                tocTitle: tocTitle,
                id: spineEntry.id
            ) else { continue }
            let chapterIndex = chapters.count
            chapters.append(parsed.chapter)
            for anchor in parsed.anchors {
                rawAnchors.append((anchor.id, chapterIndex, anchor.blockIndex, anchor.offsetInBlock))
            }
        }

        // 5. 换算锚点：块内偏移 → 章内 canonical 偏移（含块间 "\n"）
        var anchors: [String: ReaderLocation] = [:]
        for raw in rawAnchors {
            guard chapters.indices.contains(raw.chapter) else { continue }
            let chapter = chapters[raw.chapter]
            guard chapter.blocks.indices.contains(raw.block) else { continue }
            // 前 N 块长度 + N 个块间分隔符
            let before = chapter.blocks[0..<raw.block].reduce(0) { $0 + $1.length } + raw.block
            let offset = before + raw.offset
            // 同名锚点以先出现的为准（脚注定义通常在后，引用在前）
            if anchors[raw.id] == nil {
                anchors[raw.id] = ReaderLocation(chapterIndex: raw.chapter, charOffset: offset)
            }
        }

        return BookDocument(
            title: opf.title,
            author: opf.creator,
            language: opf.language,
            chapters: chapters,
            baseURL: directoryURL,
            anchors: anchors
        )
    }

    /// TOC 的 href 与 spine href 可能一个带 `./`、一个带百分号编码，统一成查表用的键。
    static nonisolated func tocKey(_ href: String) -> String {
        let noFragment = href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? href
        let decoded = noFragment.removingPercentEncoding ?? noFragment
        return (decoded as NSString).standardizingPath
    }

    // MARK: - 内部模型

    private struct ManifestItem {
        let id: String
        let href: String
        let properties: String?
        let mediaType: String?
    }

    private struct Package {
        let title: String
        let creator: String?
        let language: String?
        let manifest: [ManifestItem]
        let spine: [String]
        /// EPUB2 的 `<spine toc="ncx">`，指向 NCX 清单项 id。
        let spineTOCID: String?
    }

    // MARK: - 解析步骤

    private static nonisolated func rootfilePath(from containerURL: URL) throws -> String {
        let data = try Self.data(at: containerURL, error: .invalidContainer(containerURL.path))
        let delegate = RootfileDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse(), let path = delegate.fullPath else {
            throw ParseError.invalidContainer(containerURL.path)
        }
        return path
    }

    private static nonisolated func package(from opfURL: URL) throws -> Package {
        let data = try Self.data(at: opfURL, error: .invalidOPF(opfURL.path))
        let delegate = OPFDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() else {
            throw ParseError.invalidOPF(opfURL.path)
        }
        guard !delegate.spine.isEmpty else { throw ParseError.missingSpine }
        return Package(
            title: delegate.title,
            creator: delegate.creator,
            language: delegate.language,
            manifest: delegate.manifest.map {
                ManifestItem(id: $0.id, href: $0.href, properties: $0.properties, mediaType: $0.mediaType)
            },
            spine: delegate.spine,
            spineTOCID: delegate.spineTOCID
        )
    }

    private static nonisolated func data(at url: URL, error: ParseError) throws -> Data {
        guard let data = try? Data(contentsOf: url) else { throw error }
        return data
    }

    // MARK: - 目录

    /// EPUB3 nav 优先，EPUB2 NCX 兜底，都拿不到就返回空表（标题再回退到章内 heading / 文件名）。
    private static nonisolated func tableOfContentsTitles(
        manifest: [ManifestItem],
        spineTOCID: String?,
        opfDir: URL
    ) -> [String: String] {
        // EPUB3：properties 含 "nav"
        if let navItem = manifest.first(where: { $0.properties?.contains("nav") == true }) {
            let url = opfDir.appendingPathComponent(navItem.href)
            if let titles = parseNavDocument(at: url), !titles.isEmpty { return titles }
        }
        // EPUB2：spine 的 toc 属性指向 NCX
        if let ncxID = spineTOCID,
           let ncxItem = manifest.first(where: { $0.id == ncxID }) {
            let url = opfDir.appendingPathComponent(ncxItem.href)
            if let titles = parseNCX(at: url), !titles.isEmpty { return titles }
        }
        // 有些书没声明 toc 属性但确实有 NCX
        if let ncxItem = manifest.first(where: {
            $0.mediaType == "application/x-dtbncx+xml" || $0.href.lowercased().hasSuffix(".ncx")
        }) {
            let url = opfDir.appendingPathComponent(ncxItem.href)
            if let titles = parseNCX(at: url), !titles.isEmpty { return titles }
        }
        return [:]
    }

    private static nonisolated func parseNavDocument(at url: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let delegate = NavDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.titles
    }

    private static nonisolated func parseNCX(at url: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let delegate = NCXDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.titles
    }

    // MARK: - 单章

    private struct ParsedChapter {
        let chapter: Chapter
        let anchors: [(id: String, blockIndex: Int, offsetInBlock: Int)]
    }

    /// 把 `url` 表达成相对 `root` 的路径（用 pathComponents 比对，不做字符串替换）。
    /// 不在 root 之下时退化成文件名。
    static nonisolated func relativePath(of url: URL, from root: URL) -> String {
        let urlComponents = url.standardizedFileURL.pathComponents
        let rootComponents = root.standardizedFileURL.pathComponents
        guard urlComponents.count > rootComponents.count,
              Array(urlComponents.prefix(rootComponents.count)) == rootComponents
        else { return url.lastPathComponent }
        return urlComponents.dropFirst(rootComponents.count).joined(separator: "/")
    }

    private static nonisolated func parseChapter(
        at url: URL,
        bookRoot: URL,
        fallbackTitle: String,
        tocTitle: String?,
        id: String
    ) -> ParsedChapter? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        // 章节文件所在目录 —— `<img src>` 是相对它解析的，不是相对书源根目录。
        // 大量 EPUB 把内容放在 OEBPS/ 这类子目录里，按根目录解析会全部找不到图。
        let delegate = ChapterDelegate(
            chapterDirectory: url.deletingLastPathComponent(),
            bookRoot: bookRoot
        )
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() else { return nil }

        // 标题优先链：真目录 → 章内首个 heading → 文件名。
        // **不再用 `<head><title>`** —— 很多中文 EPUB 在那里放的是书名，
        // 于是目录每一行都显示书名（bug.md：「目录有问题 没有正确显示章节 全是一样的」）。
        let title = tocTitle
            ?? delegate.firstHeadingText
            ?? fallbackTitle

        return ParsedChapter(
            chapter: Chapter(id: id, title: title, blocks: delegate.blocks),
            anchors: delegate.anchors
        )
    }
}

// MARK: - XML 委托（nonisolated，后台线程安全）

private final nonisolated class RootfileDelegate: NSObject, XMLParserDelegate {
    var fullPath: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "rootfile", let path = attributeDict["full-path"], !path.isEmpty {
            fullPath = path
        }
    }
}

private final nonisolated class OPFDelegate: NSObject, XMLParserDelegate {
    var title = ""
    var creator: String?
    var language: String?
    var manifest: [(id: String, href: String, properties: String?, mediaType: String?)] = []
    var spine: [String] = []
    var spineTOCID: String?
    private var collectedText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        collectedText = ""
        if elementName == "item", let id = attributeDict["id"], let href = attributeDict["href"] {
            manifest.append((
                id: id,
                href: href,
                properties: attributeDict["properties"],
                mediaType: attributeDict["media-type"]
            ))
        } else if elementName == "itemref", let idref = attributeDict["idref"] {
            spine.append(idref)
        } else if elementName == "spine", let toc = attributeDict["toc"] {
            spineTOCID = toc
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        collectedText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = collectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "title", title.isEmpty {
            title = trimmed
        } else if elementName == "creator", creator == nil {
            creator = trimmed
        } else if elementName == "language", language == nil {
            language = trimmed
        }
        collectedText = ""
    }
}

/// EPUB3 导航文档：只取 `<nav epub:type="toc">` 里的 `<a href>` + 文字。
private final nonisolated class NavDelegate: NSObject, XMLParserDelegate {
    var titles: [String: String] = [:]
    private var inTOCNav = false
    private var navDepth = -1
    private var depth = 0
    private var currentHref: String?
    private var collected = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        depth += 1
        let name = elementName.lowercased()
        if name == "nav" {
            // epub:type 常带命名空间前缀，逐个属性值找 "toc"
            let isTOC = attributeDict.values.contains { $0.lowercased() == "toc" }
            if isTOC && !inTOCNav {
                inTOCNav = true
                navDepth = depth
            }
            return
        }
        guard inTOCNav else { return }
        if name == "a", let href = attributeDict["href"] {
            currentHref = href
            collected = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inTOCNav, currentHref != nil else { return }
        collected += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        if inTOCNav, name == "a", let href = currentHref {
            let text = collected.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !text.isEmpty {
                let key = EPUBParser.tocKey(href)
                if titles[key] == nil { titles[key] = text }
            }
            currentHref = nil
            collected = ""
        }
        if name == "nav", navDepth == depth {
            inTOCNav = false
            navDepth = -1
        }
        depth -= 1
    }
}

/// EPUB2 NCX：`<navMap>` 里成对的 `<navLabel><text>` 与 `<content src>`。
private final nonisolated class NCXDelegate: NSObject, XMLParserDelegate {
    var titles: [String: String] = [:]
    private var inNavMap = false
    private var depth = 0
    private var navMapDepth = -1
    private var inNavLabel = false
    private var pendingText = ""
    private var pendingLabel: String?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        depth += 1
        let name = elementName.lowercased()
        if name == "navmap" {
            inNavMap = true
            navMapDepth = depth
            return
        }
        guard inNavMap else { return }
        if name == "navlabel" {
            inNavLabel = true
            pendingText = ""
        } else if name == "content", let src = attributeDict["src"] {
            let key = EPUBParser.tocKey(src)
            if let label = pendingLabel, titles[key] == nil { titles[key] = label }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inNavMap, inNavLabel else { return }
        pendingText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        if inNavMap, name == "navlabel" {
            let text = pendingText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            pendingLabel = text.isEmpty ? nil : text
            inNavLabel = false
            pendingText = ""
        }
        if name == "navmap", navMapDepth == depth {
            inNavMap = false
            navMapDepth = -1
        }
        depth -= 1
    }
}

/// 章节正文：产出富内容块 + 锚点表。
private final nonisolated class ChapterDelegate: NSObject, XMLParserDelegate {
    var blocks: [Block] = []
    var anchors: [(id: String, blockIndex: Int, offsetInBlock: Int)] = []
    /// 章内首个 heading 文本，作为目录标题的第二顺位回退。
    var firstHeadingText: String?

    /// 本文件所在目录。`<img src>` 相对它解析。
    private let chapterDirectory: URL
    /// 书源根目录。图片最终存成相对它的路径（`ImageRef.path` 的约定）。
    private let bookRoot: URL

    init(chapterDirectory: URL, bookRoot: URL) {
        self.chapterDirectory = chapterDirectory
        self.bookRoot = bookRoot
    }

    private var depth = 0
    private var currentBlockType: BlockType?
    private var currentBlockOpener: String?
    private var currentRuns: [InlineRun] = []
    private var skipDepth = -1

    /// 内联强调栈。`<em>` 里嵌 `<b>` 时取并集。
    private var emphasisStack: [InlineRun.Emphasis] = []

    /// 正在收集的脚注角标（`<sup>` 或带 fragment 的 `<a>`）。
    ///
    /// 先当普通文本收进 `currentRuns` 并挂上哨兵 noteID，结束时再决定它是脚注、上标
    /// 还是普通文字 —— 这样**不改动任何字符**，`Chapter.plainText` 与所有偏移保持不变。
    private struct MarkerCapture {
        let rootName: String
        let rootDepth: Int
        let startIndex: Int
        var target: String?
        var sawSup: Bool
        var forceNote: Bool
    }
    private var capture: MarkerCapture?
    private static let captureSentinel = "\u{0}note-capture"

    enum BlockType {
        case heading(level: Int)
        case paragraph
        case quote
        case caption
        case listItem(marker: String, level: Int)
    }

    /// 列表嵌套栈：`<ol>` 维护自动编号，`<ul>` 只提供层级。
    private struct ListState {
        let ordered: Bool
        var nextIndex: Int = 1
    }
    private var listStack: [ListState] = []

    private static let skippedElements: Set<String> = ["script", "style"]
    private static let paragraphLikeElements: Set<String> = [
        "p", "div", "li", "section", "article", "aside", "dd", "dt", "td", "th"
    ]

    // MARK: 元素开始

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        depth += 1

        guard skipDepth < 0 else { return }

        if Self.skippedElements.contains(name) {
            skipDepth = depth
            return
        }

        // 插图：自闭合，遇到即产出一个图片块
        if name == "img" || (name == "image" && attributeDict["xlink:href"] != nil) {
            let src = attributeDict["src"] ?? attributeDict["xlink:href"]
            if let src, !src.isEmpty {
                flushCurrentBlock()
                blocks.append(.image(ImageRef(
                    path: resolveImagePath(src),
                    alt: attributeDict["alt"]
                )))
            }
            return
        }

        // 脚注引用：<a epub:type="noteref">、role="doc-noteref"、或 href 带 fragment 的链接。
        // 先整段收下，结束时再判断是不是角标（普通站内链接保持原样）。
        if name == "a" {
            handleAnchorStart(attributeDict)
            if capture != nil {
                if attributeDict["id"] != nil { recordAnchor(attributeDict) }
                return
            }
        }

        // `<sup>`：可能是脚注编号（外面套了 <a> 或本身就是超链接），也可能只是数学上标。
        if name == "sup" {
            guard currentBlockType != nil else { return }
            if var active = capture {
                active.sawSup = true
                capture = active
            } else {
                capture = MarkerCapture(
                    rootName: name,
                    rootDepth: depth,
                    startIndex: currentRuns.count,
                    target: nil,
                    sawSup: true,
                    forceNote: false
                )
            }
            return
        }

        // 强调
        if let emphasis = Self.emphasis(for: name) {
            emphasisStack.append(emphasis)
            return
        }

        // 标题元素独占一块，遇到时先刷掉当前块
        if let level = Self.headingLevel(for: name) {
            flushCurrentBlock()
            currentBlockType = .heading(level: level)
            currentBlockOpener = name
            recordAnchor(attributeDict)
            return
        }

        if name == "ol" || name == "ul" {
            listStack.append(ListState(ordered: name == "ol"))
            return
        }

        if currentBlockType == nil {
            if name == "blockquote" {
                currentBlockType = .quote
                currentBlockOpener = name
            } else if name == "li" {
                let level = max(0, listStack.count - 1)
                let marker: String
                if let index = listStack.indices.last, listStack[index].ordered {
                    marker = "\(listStack[index].nextIndex)."
                    listStack[index].nextIndex += 1
                } else {
                    marker = "•"
                }
                currentBlockType = .listItem(marker: marker, level: level)
                currentBlockOpener = name
            } else if Self.isCaptionElement(name: name, attributes: attributeDict) {
                currentBlockType = .caption
                currentBlockOpener = name
            } else if Self.paragraphLikeElements.contains(name) {
                currentBlockType = .paragraph
                currentBlockOpener = name
            }
        }

        // 记录 id 必须在**块的归属确定之后**：`<p id="note12">` 这类锚点载体
        // 本身就是开启新块的那个元素，先判 currentBlockType 会把它整条跳过。
        recordAnchor(attributeDict)
    }

    /// 记录元素上的 `id` 作为跳转锚点。仅当当前确实处在某个文本块内才记。
    private func recordAnchor(_ attributes: [String: String]) {
        guard let anchorID = attributes["id"], !anchorID.isEmpty, currentBlockType != nil else { return }
        anchors.append((id: anchorID, blockIndex: blocks.count, offsetInBlock: currentRunsTextLength))
    }

    /// `<img src>` → **相对书源根目录**的路径。
    ///
    /// src 是相对当前 XHTML 文件所在目录的。这一点很容易搞错：
    /// 《复杂》的内容文件在根目录，按根目录解析侥幸正确；而 Gutenberg 的书放在 `OEBPS/`，
    /// 按根目录解析会让所有图片指向不存在的路径（表现为首页一个空占位框）。
    private func resolveImagePath(_ src: String) -> String {
        let decoded = src.removingPercentEncoding ?? src
        // 带 scheme 或已是绝对路径的原样保留
        guard !decoded.hasPrefix("/"), URL(string: decoded)?.scheme == nil else { return decoded }
        let absolute = chapterDirectory.appendingPathComponent(decoded)
        return EPUBParser.relativePath(of: absolute, from: bookRoot)
    }

    private static func isNoteref(_ attributes: [String: String]) -> Bool {
        for (key, value) in attributes {
            let k = key.lowercased()
            let v = value.lowercased()
            if k.hasSuffix("type"), v == "noteref" { return true }
            if k == "role", v == "doc-noteref" { return true }
        }
        return false
    }

    /// 除了标准 `epub:type="noteref"`，有些书只在 `id`/`class` 里写 `noteref`（Gutenberg 常见）。
    private static func looksLikeNoteref(_ attributes: [String: String]) -> Bool {
        if isNoteref(attributes) { return true }
        for key in ["id", "class"] {
            if let value = attributes[key]?.lowercased(), value.contains("noteref") {
                return true
            }
        }
        return false
    }

    /// 从 `href` 里取 fragment。跨文件的 `notes.xhtml#note8` 与 `#note8` 一样对待——
    /// 锚点表按 id 索引，不区分文件。
    private static func linkFragment(_ href: String) -> String? {
        guard let hash = href.firstIndex(of: "#") else { return nil }
        let raw = String(href[href.index(after: hash)...])
        guard !raw.isEmpty else { return nil }
        return raw.removingPercentEncoding ?? raw
    }

    /// 角标文字是否像脚注编号：`8`、`[8]`、`（8）`、`①`、`*` 等。
    /// 太长或含正常单词的链接（如 `chapter two`）不认。
    private static func isNoteMarkerText(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 12 else { return false }
        let allowed = CharacterSet(charactersIn: "()[]{}（）【】［］〔〕.．,，*＊†‡§#＃注註释釋")
        var hasMarker = false
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            if CharacterSet.decimalDigits.contains(scalar) {
                hasMarker = true
                continue
            }
            if (0x2460...0x24FF).contains(scalar.value) || (0x2776...0x2793).contains(scalar.value) {
                hasMarker = true
                continue
            }
            guard allowed.contains(scalar) else { return false }
        }
        return hasMarker
    }

    private func handleAnchorStart(_ attributes: [String: String]) {
        guard currentBlockType != nil else { return }
        let fragment = attributes["href"].flatMap(Self.linkFragment)
        let noteref = Self.looksLikeNoteref(attributes)
        if var active = capture {
            if active.target == nil, let fragment { active.target = fragment }
            if noteref { active.forceNote = true }
            capture = active
            return
        }
        guard let fragment else { return }
        capture = MarkerCapture(
            rootName: "a",
            rootDepth: depth,
            startIndex: currentRuns.count,
            target: fragment,
            sawSup: false,
            forceNote: noteref
        )
    }

    private func finalizeCapture() {
        guard let active = capture else { return }
        capture = nil
        let start = min(active.startIndex, currentRuns.count)
        guard start < currentRuns.count else { return }
        let text = currentRuns[start...].map(\.text).joined()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let markerLike = Self.isNoteMarkerText(trimmed)
        let resolvesToNote = active.target != nil && (active.forceNote || markerLike)

        for index in start..<currentRuns.count where currentRuns[index].noteID == Self.captureSentinel {
            if resolvesToNote, let target = active.target {
                currentRuns[index].noteID = target
            } else {
                currentRuns[index].noteID = nil
                if active.sawSup {
                    currentRuns[index].isSuperscript = true
                }
            }
        }
    }

    private static func emphasis(for element: String) -> InlineRun.Emphasis? {
        switch element {
        case "em", "i": return .italic
        case "b", "strong": return .bold
        default: return nil
        }
    }

    // MARK: 文本

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard skipDepth < 0, currentBlockType != nil else { return }
        appendRun(string)
    }

    /// 追加一段文字，带上当前的强调与脚注锚点。
    ///
    /// **在追加时就完成空白归一**（而不是等 flush）：锚点偏移是按当前累积文本记录的，
    /// 若留到 flush 才折叠空白，此前记下的偏移就会整体偏大。
    private func appendRun(_ raw: String) {
        guard var text = Self.collapseWhitespace(raw), !text.isEmpty else { return }

        let emphasis = emphasisStack.reduce(InlineRun.Emphasis.none) { Self.combine($0, $1) }
        let activeNoteID = capture != nil ? Self.captureSentinel : nil
        if let last = currentRuns.last,
           last.emphasis == emphasis,
           last.noteID == activeNoteID {
            // 只处理**交接处**的空格，绝不把整段重新拼起来再折叠 ——
            // XMLParser 对一个文本节点会回调很多次，重扫整段是 O(n²)，
            // 实测能让整库分页从几分钟劣化到几十分钟。
            if last.text.hasSuffix(" "), text.hasPrefix(" ") {
                text.removeFirst()
            }
            guard !text.isEmpty else { return }
            currentRuns[currentRuns.count - 1].text += text
        } else {
            currentRuns.append(InlineRun(text, emphasis: emphasis, noteID: activeNoteID))
        }
    }

    /// 把各种空白折成单个半角空格，并折叠连续空格。返回 nil 表示全空白。
    private static func collapseWhitespace(_ raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        var result = ""
        result.reserveCapacity(raw.count)
        var lastWasSpace = false
        for char in raw {
            if char.isWhitespace || char == "\u{3000}" || char == "\u{00A0}" {
                if !lastWasSpace {
                    result.append(" ")
                    lastWasSpace = true
                }
            } else {
                result.append(char)
                lastWasSpace = false
            }
        }
        return result
    }

    private static func combine(_ a: InlineRun.Emphasis, _ b: InlineRun.Emphasis) -> InlineRun.Emphasis {
        switch (a, b) {
        case (.none, let x), (let x, .none): return x
        case (.bold, .italic), (.italic, .bold): return .boldItalic
        case (.boldItalic, _), (_, .boldItalic): return .boldItalic
        case (.bold, .bold): return .bold
        case (.italic, .italic): return .italic
        }
    }

    /// 当前块已累积的**字符数**（供锚点定位用，此时还未归一，按当前 run 原样计）。
    private var currentRunsTextLength: Int {
        currentRuns.reduce(0) { $0 + $1.text.utf16.count }
    }

    // MARK: 元素结束

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()

        if skipDepth == depth {
            skipDepth = -1
        }

        if let active = capture, active.rootDepth == depth, active.rootName == name {
            finalizeCapture()
        }

        if Self.emphasis(for: name) != nil {
            _ = emphasisStack.popLast()
        }

        if name == "ol" || name == "ul", !listStack.isEmpty {
            listStack.removeLast()
        }

        if name == currentBlockOpener {
            flushCurrentBlock()
        }

        depth -= 1
    }

    private static func headingLevel(for element: String) -> Int? {
        switch element {
        case "h1": return 1
        case "h2": return 2
        case "h3": return 3
        case "h4": return 4
        case "h5": return 5
        case "h6": return 6
        default: return nil
        }
    }

    /// 图注元素的识别：
    /// - 语义标签 `<figcaption>` / `<caption>`；
    /// - `class` / `epub:type` / `role` 含 `caption`（覆盖 `class="caption"`、`ebm_caption0`、`figure-caption` 等）；
    /// - Gutenberg 常见的图容器 `class="fig"` / `figcenter` / `figleft` / `figright`；
    /// - `span.caption`（有的书把图注放在图片后面的独立 span 里）。
    private static func isCaptionElement(name: String, attributes: [String: String]) -> Bool {
        if name == "figcaption" || name == "caption" { return true }
        for (key, value) in attributes {
            let k = key.lowercased()
            let lowered = value.lowercased()
            guard k == "class" || k == "role" || k.hasSuffix(":type") else { continue }
            for token in lowered.split(whereSeparator: { $0.isWhitespace }) {
                let token = String(token)
                if token.contains("caption") { return true }
                if k == "class", name != "span", token.hasPrefix("fig") { return true }
                if k.hasSuffix(":type"), token == "figure" { return true }
            }
        }
        return false
    }

    /// 图片紧邻的普通段落若以「图 1.3 …」「Figure 2 …」这类图号开头，视为图注。
    ///
    /// 只按稳定前缀判断并限制长度，避免把普通正文误判成图注；
    /// 只改变块的语义类型，**不动任何字符**。
    private static func looksLikeImageCaption(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 400 else { return false }
        let lower = trimmed.lowercased()

        if lower.hasPrefix("图") || lower.hasPrefix("圖") {
            let rest = lower.dropFirst().trimmingCharacters(in: .whitespaces)
            if let first = rest.first,
               first.isNumber || "一二三四五六七八九十百零〇：:".contains(first) {
                return true
            }
            if rest.hasPrefix("注") || rest.hasPrefix("註") {
                return rest.dropFirst().trimmingCharacters(in: .whitespaces).hasPrefix("：")
                    || rest.dropFirst().trimmingCharacters(in: .whitespaces).hasPrefix(":")
            }
            return false
        }

        let prefixes = ["figure", "fig.", "fig ", "illustration", "plate", "chart", "diagram", "map", "table"]
        for prefix in prefixes where lower.hasPrefix(prefix) {
            let rest = lower.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return rest.first?.isNumber == true
        }
        return false
    }

    private func flushCurrentBlock() {
        defer {
            currentBlockType = nil
            currentBlockOpener = nil
            currentRuns = []
            capture = nil
        }
        guard let type = currentBlockType else { return }

        var runs = currentRuns
        // 块首的空格要裁掉。裁了几个字符，本块已记录的锚点偏移就要相应前移 ——
        // 否则锚点会指到正文里偏右的位置。
        var leadingTrim = 0
        if !runs.isEmpty {
            while !runs.isEmpty, runs[0].text.hasPrefix(" ") {
                runs[0].text.removeFirst()
                leadingTrim += 1
                if runs[0].text.isEmpty { runs.removeFirst() }
            }
        }
        if !runs.isEmpty {
            while !runs.isEmpty, runs[runs.count - 1].text.hasSuffix(" ") {
                runs[runs.count - 1].text.removeLast()
                if runs[runs.count - 1].text.isEmpty { runs.removeLast() }
            }
        }
        guard !runs.isEmpty else { return }

        let blockIndex = blocks.count
        if leadingTrim > 0 {
            for index in anchors.indices where anchors[index].blockIndex == blockIndex {
                anchors[index].offsetInBlock = max(0, anchors[index].offsetInBlock - leadingTrim)
            }
        }

        switch type {
        case let .heading(level):
            let text = runs.map(\.text).joined()
            if firstHeadingText == nil, !text.isEmpty { firstHeadingText = text }
            blocks.append(.heading(level: level, runs: runs))
        case .paragraph:
            let text = runs.map(\.text).joined()
            if let last = blocks.last, last.isImage, Self.looksLikeImageCaption(text) {
                blocks.append(.caption(runs: runs))
            } else {
                blocks.append(.paragraph(runs: runs))
            }
        case .quote:
            blocks.append(.quote(runs: runs))
        case .caption:
            blocks.append(.caption(runs: runs))
        case let .listItem(marker, level):
            blocks.append(.listItem(runs: runs, marker: marker, level: level))
        }
    }
}
