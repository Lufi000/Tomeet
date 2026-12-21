import Foundation
import UIKit
import Testing
@testable import Tomeet

struct ReaderViewModelTests {
    /// 在临时目录构造一个已解压 EPUB fixture，供 VM 解析/分页。
    @MainActor
    private func makeFixtureViewModel(book: Book, pageSize: CGSize = CGSize(width: 390, height: 700)) throws -> (ReaderViewModel, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ReaderVM-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        let container = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
          <rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
        try container.write(to: root.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)

        let longParagraph = String(repeating: "Text enough to page. ", count: 80)
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="uid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="uid">test</dc:identifier>
            <dc:title>VM Sample</dc:title>
            <dc:creator>A</dc:creator>
            <dc:language>en</dc:language>
          </metadata>
          <manifest>
            <item id="c0" href="c0.xhtml" media-type="application/xhtml+xml"/>
            <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="c0"/><itemref idref="c1"/></spine>
        </package>
        """
        try opf.write(to: root.appendingPathComponent("content.opf"), atomically: true, encoding: .utf8)

        let c0 = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
        <head><title>One</title></head>
        <body><h1>One</h1><p>\(longParagraph)</p></body>
        </html>
        """
        try c0.write(to: root.appendingPathComponent("c0.xhtml"), atomically: true, encoding: .utf8)

        let c1 = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
        <head><title>Two</title></head>
        <body><h1>Two</h1><p>\(longParagraph)</p></body>
        </html>
        """
        try c1.write(to: root.appendingPathComponent("c1.xhtml"), atomically: true, encoding: .utf8)

        return (ReaderViewModel(book: book, provider: { _ in root }), root)
    }

    @MainActor
    @Test func loadsToReadyWithRestoredLocation() async throws {
        let book = Book(title: "VM Sample", author: "A", format: .epub)
        book.sourceFileName = "fixture"
        book.currentLocation = ReaderLocation(chapterIndex: 1, charOffset: 0).encoded
        let (viewModel, _) = try makeFixtureViewModel(book: book)
        await viewModel.loadBook(pageSize: CGSize(width: 390, height: 700))
        // 后台解析完成（Task.detached .value 回收后 phase 应更新）
        for _ in 0..<100 where viewModel.phase == .loading {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(viewModel.phase == .ready)
        #expect(viewModel.totalPages > 0)
        #expect(viewModel.currentGlobalIndex > 0, "恢复位置在第 2 章，不应落在第 0 页")
    }

    @MainActor
    @Test func reportsWhetherLocationWasRestored() throws {
        let saved = Book(title: "VM Sample", author: "A", format: .epub)
        saved.currentLocation = ReaderLocation(chapterIndex: 0, charOffset: 0).encoded
        let (restored, _) = try makeFixtureViewModel(book: saved)
        #expect(restored.hasRestoredLocation, "带存档位置进入阅读，应标记为恢复阅读")

        let fresh = Book(title: "VM Sample", author: "A", format: .epub)
        let (opened, _) = try makeFixtureViewModel(book: fresh)
        #expect(!opened.hasRestoredLocation, "没有存档位置时不是恢复阅读，不应播入场翻页")
    }

    @MainActor
    @Test func reopeningRecentBookUsesCachedSessionWithoutLoading() async throws {
        let book = Book(title: "VM Sample", author: "A", format: .epub)
        book.sourceFileName = "fixture"
        let (first, root) = try makeFixtureViewModel(book: book)
        first.apply(settings: ReaderSettings(theme: .paper))
        await first.loadBook(pageSize: CGSize(width: 390, height: 700))
        var waited = 0
        while first.phase != .ready && waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        try #require(first.phase == .ready)

        // 同一本书再次打开：命中「最近在读」缓存，同步就绪，不再进 loading 翻空白页。
        let again = ReaderViewModel(book: book, provider: { _ in root })
        again.apply(settings: ReaderSettings(theme: .paper))
        again.loadBook(pageSize: CGSize(width: 390, height: 700))
        #expect(again.phase == .ready, "缓存命中应直接 ready")
        #expect(again.totalPages == first.totalPages)

        // 换主题不参与分页 key：依然命中缓存，渲染层按角色重上墨色。
        let themed = ReaderViewModel(book: book, provider: { _ in root })
        themed.apply(settings: ReaderSettings(theme: .ink))
        themed.loadBook(pageSize: CGSize(width: 390, height: 700))
        #expect(themed.phase == .ready, "换主题后重开也应命中分页缓存")
    }

    @MainActor
    @Test func missingSourceFailsWithMessage() async {
        let book = Book(title: "No Source", author: "A", format: .epub)
        book.sourceFileName = "nonexistent"
        let viewModel = ReaderViewModel(book: book, provider: { _ in nil })
        await viewModel.loadBook(pageSize: CGSize(width: 390, height: 700))
        #expect(viewModel.phase == .failed("Book source not found: nonexistent"))
    }

    @MainActor
    @Test func changingMarginTriggersRepagination() async throws {
        let book = Book(title: "VM Sample", author: "A", format: .epub)
        book.sourceFileName = "fixture"
        let (viewModel, _) = try makeFixtureViewModel(book: book)
        let settings = ReaderSettings()
        viewModel.apply(settings: settings)
        await viewModel.loadBook(pageSize: CGSize(width: 390, height: 700))
        var waited = 0
        while viewModel.phase != .ready && waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        try #require(viewModel.phase == .ready)
        let firstTotal = viewModel.totalPages

        let newSettings = ReaderSettings(
            horizontalMargin: 120,
            verticalMargin: 160
        )
        viewModel.apply(settings: newSettings)
        #expect(viewModel.phase == .loading, "边距变化应立即触发重新分页")
        waited = 0
        while viewModel.phase != .ready && waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        try #require(viewModel.phase == .ready)
        #expect(viewModel.totalPages != firstTotal, "边距变化应改变总页数")
    }


    /// 换主题只重上墨色、不重新解析/分页：会话不变，按角色重上色的文字切到新主题色。
    @MainActor
    @Test func changingThemeRecolorsWithoutRepagination() async throws {
        let book = Book(title: "VM Sample", author: "A", format: .epub)
        book.sourceFileName = "fixture"
        let (viewModel, _) = try makeFixtureViewModel(book: book)
        let settings = ReaderSettings(theme: .paper)
        viewModel.apply(settings: settings)
        await viewModel.loadBook(pageSize: CGSize(width: 390, height: 700))
        var waited = 0
        while viewModel.phase != .ready && waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        try #require(viewModel.phase == .ready)
        let firstSession = try #require(viewModel.session)
        let page = try #require(viewModel.session?.pageMap.textPage(globalIndex: viewModel.currentGlobalIndex))

        // 模拟在 Themes & Settings 里点 Ink：面板的回调会立刻 apply，不关面板也不重新分页。
        settings.setTheme(.ink, isDarkAppearance: false)
        viewModel.apply(settings: settings)
        #expect(viewModel.resolvedTheme == .ink, "解析后的主题应切到 Ink")
        #expect(viewModel.phase == .ready, "换主题不应把阅读页打回 loading")
        #expect(viewModel.session === firstSession, "换主题不应重新解析/分页")

        let recolored = ChapterPager.applyingTheme(.ink, to: page.text)
        let expectedText = UIColor(ReaderTheme.ink.textColor)
        var foundTextRun = false
        recolored.enumerateAttribute(
            .tomeetThemeRole,
            in: NSRange(location: 0, length: recolored.length)
        ) { value, range, _ in
            guard let raw = value as? NSString,
                  ThemeTextRole(rawValue: raw as String) == .text else { return }
            let color = recolored.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? UIColor
            if color == expectedText { foundTextRun = true }
        }
        #expect(foundTextRun, "正文角色应被重上为主题文字色")
    }

    /// 自动夜间：App 启动时系统外观已经是深色，也要解析到深色主题。
    @MainActor
    @Test func autoNightResolvesDarkThemeFromInitialAppearance() {
        let settings = ReaderSettings(autoNightTheme: true, lightTheme: .paper, darkTheme: .ink)
        let book = Book(title: "X", author: "A", format: .epub)
        let viewModel = ReaderViewModel(book: book, provider: { _ in nil })
        viewModel.apply(settings: settings)
        #expect(viewModel.resolvedTheme == .paper)
        viewModel.updateAppearance(isDark: true)
        #expect(viewModel.resolvedTheme == .ink)
    }

    /// 改字号会整本重排：位置必须**跟着文字走**，而不是跟着页码走。
    /// 这条守住「回到在读的那一页」—— 重排后仍停在同一段文字上，而不是被打回第 1 页。
    @MainActor
    @Test func repaginationKeepsReadingPosition() async throws {
        let book = Book(title: "VM Sample", author: "A", format: .epub)
        book.sourceFileName = "fixture"
        let (viewModel, _) = try makeFixtureViewModel(book: book)
        viewModel.apply(settings: ReaderSettings())
        await viewModel.loadBook(pageSize: CGSize(width: 390, height: 700))
        var waited = 0
        while viewModel.phase != .ready && waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        try #require(viewModel.phase == .ready)

        // 模拟翻几页
        let target = min(3, viewModel.totalPages - 1)
        viewModel.settle(globalIndex: target)
        let before = try #require(viewModel.currentPageLocation)

        viewModel.apply(settings: ReaderSettings(fontSizeOffset: 4))
        waited = 0
        while viewModel.phase != .ready && waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        try #require(viewModel.phase == .ready)

        let page = try #require(viewModel.session?.pageMap.textPage(globalIndex: viewModel.currentGlobalIndex))
        #expect(
            page.characterRange.contains(before.charOffset),
            "重排后应停回同一个字符偏移所在的页（偏移 \(before.charOffset)，当前页 \(page.characterRange)）"
        )
    }
}
