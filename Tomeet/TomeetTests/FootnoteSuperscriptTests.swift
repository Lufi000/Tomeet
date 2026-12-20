import Foundation
import Testing
import UIKit
@testable import Tomeet

/// 截图里普通字号的 8、9 来自只写了 `<sup>` / 普通 `<a href="#...">` 的 EPUB。
/// 这些写法也要变成上标角标且可点击，同时不能改动正文串长度。
struct FootnoteSuperscriptTests {

    private func makeFixture(body: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FootnoteSup-Tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("META-INF"),
            withIntermediateDirectories: true
        )

        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """.write(
            to: root.appendingPathComponent("META-INF/container.xml"),
            atomically: true,
            encoding: .utf8
        )

        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>书名</title></head>
        <body>\(body)</body></html>
        """.write(
            to: root.appendingPathComponent("c0.xhtml"),
            atomically: true,
            encoding: .utf8
        )

        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="uid">fixture</dc:identifier>
            <dc:title>脚注上标测试</dc:title><dc:creator>测试</dc:creator><dc:language>zh</dc:language>
          </metadata>
          <manifest>
            <item id="c0" href="c0.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="c0"/></spine>
        </package>
        """.write(
            to: root.appendingPathComponent("content.opf"),
            atomically: true,
            encoding: .utf8
        )
        return root
    }

    private func paginate(_ document: BookDocument) -> [TextPage] {
        ChapterPager.paginate(
            book: document,
            context: PaginationContext(pageSize: CGSize(width: 390, height: 700))
        )[0].pages
    }

    @Test func supWrappingAnchorBecomesNoteref() throws {
        let url = try makeFixture(body: """
        <p>原文<sup><a href="#note8">8</a></sup>继续。</p>
        <p id="note8">8 注释内容。</p>
        """)
        let document = try EPUBParser.parseBook(at: url)
        let block = try #require(document.chapters.first?.blocks.first)
        #expect(block.runs.contains(InlineRun("8", noteID: "note8")))
        #expect(block.text == "原文8继续。", "角标不改变正文文字与长度")
        #expect(document.noteText(for: "note8") == "8 注释内容。")

        let pages = paginate(document)
        let attributed = try #require(pages.first?.text)
        let range = (attributed.string as NSString).range(of: "8")
        let noteFont = try #require(attributed.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)
        let bodyFont = try #require(attributed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(noteFont.pointSize < bodyFont.pointSize, "角标应比正文小")
        let baseline = attributed.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? Double
        #expect((baseline ?? 0) > 0, "角标应抬升成上标")
        #expect(attributed.attribute(.tomeetNoteref, at: range.location, effectiveRange: nil) as? String == "note8")
    }

    @Test func anchorWrappingSupAndCrossFileHrefBecomesNoteref() throws {
        let url = try makeFixture(body: """
        <p>巴西：亚马孙雨林。几十万只行军蚁<a href="notes.xhtml#fn9"><sup>9</sup></a> (army ant) 在行进。</p>
        <p id="fn9">9 行军蚁的注释。</p>
        """)
        let document = try EPUBParser.parseBook(at: url)
        let block = try #require(document.chapters.first?.blocks.first)
        #expect(block.runs.contains(InlineRun("9", noteID: "fn9")))
        #expect(block.text == "巴西：亚马孙雨林。几十万只行军蚁9 (army ant) 在行进。")
        #expect(document.noteText(for: "fn9") == "9 行军蚁的注释。")
    }

    @Test func plainAnchorWithMarkerTextBecomesNoteref() throws {
        let url = try makeFixture(body: ##"<p>文<a href="#n1">[1]</a>。</p>"##)
        let document = try EPUBParser.parseBook(at: url)
        let runs = try #require(document.chapters.first?.blocks.first?.runs)
        #expect(runs.contains(InlineRun("[1]", noteID: "n1")))
        #expect(runs.map(\.text).joined() == "文[1]。")
    }

    @Test func unlinkedSuperscriptStaysSuperscriptedButNotClickable() throws {
        let url = try makeFixture(body: "<p>x<sup>2</sup></p>")
        let document = try EPUBParser.parseBook(at: url)
        let runs = try #require(document.chapters.first?.blocks.first?.runs)
        let supRun = try #require(runs.first(where: { $0.text == "2" }))
        #expect(supRun.isSuperscript)
        #expect(supRun.noteID == nil)
        #expect(document.chapters[0].plainText == "x2")

        let pages = paginate(document)
        let attributed = try #require(pages.first?.text)
        let index = (attributed.string as NSString).range(of: "2").location
        let baseline = attributed.attribute(.baselineOffset, at: index, effectiveRange: nil) as? Double
        #expect((baseline ?? 0) > 0)
        #expect(attributed.attribute(.tomeetNoteref, at: index, effectiveRange: nil) == nil)
    }

    @Test func ordinaryInternalLinkIsNotTurnedIntoFootnote() throws {
        let url = try makeFixture(body: ##"<p>see <a href="#chapter2">chapter two</a>.</p>"##)
        let document = try EPUBParser.parseBook(at: url)
        let block = try #require(document.chapters.first?.blocks.first)
        #expect(block.text == "see chapter two.")
        #expect(block.runs.allSatisfy { $0.noteID == nil && !$0.isSuperscript })
    }

    @Test func asideAnchorProvidesNoteText() throws {
        let url = try makeFixture(body: """
        <p>正文<sup><a href="#note8">8</a></sup>。</p>
        <aside id="note8"><p>8 注释在 aside 里。</p></aside>
        """)
        let document = try EPUBParser.parseBook(at: url)
        #expect(document.anchors["note8"] != nil)
        #expect(document.noteText(for: "note8") == "8 注释在 aside 里。")
    }

    @Test func superscriptMarkersKeepPlainTextAndRangesAligned() throws {
        let url = try makeFixture(body: """
        <p>\(String(repeating: "一些思想是由简单的思想组合而成", count: 20))<sup><a href="#note8">8</a></sup>，后面。</p>
        """)
        let document = try EPUBParser.parseBook(at: url)
        let chapter = try #require(document.chapters.first)
        let pages = paginate(document)
        let full = chapter.plainText as NSString
        var covered = 0
        for page in pages {
            #expect(page.text.string == full.substring(with: page.characterRange))
            covered += page.characterRange.length
        }
        #expect(covered == chapter.textLength)
    }
}
