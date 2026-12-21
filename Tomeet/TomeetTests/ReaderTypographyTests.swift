import Foundation
import Testing
import UIKit
@testable import Tomeet

/// 阅读器排版体验：章节标题只显示一次、引文块与正文有明显区分。
struct ReaderTypographyTests {
    private var context: PaginationContext {
        PaginationContext(pageSize: CGSize(width: 390, height: 700))
    }

    private func longBody() -> Block {
        .paragraph(String(
            repeating: "想象一下，为了拥有美好的生活，你必须穿越一片危险的丛林。你可以安全地留在原地。",
            count: 20
        ))
    }

    @Test func paragraphFirstBlockMatchingTitleSuppressesDecorativeHeader() throws {
        let title = "第一章 复杂性是什么"
        let book = BookDocument(title: "T", author: nil, language: "zh", chapters: [
            Chapter(id: "c", title: title, blocks: [
                .paragraph(title),
                longBody(),
            ])
        ])
        let pages = try #require(ChapterPager.paginate(book: book, context: context).first?.pages)
        #expect(pages[0].header == nil, "正文首行已经是章标题，不应再叠一个装饰标题")
        #expect(pages[0].displaysChapterTitle, "章首页正文已显示标题，顶栏不应重复显示")
        #expect(pages.dropFirst().allSatisfy { !$0.displaysChapterTitle })

        // 去重只影响 PageHeader，正文串仍是 canonical 子串。
        let fullText = book.chapters[0].plainText as NSString
        for page in pages {
            #expect(page.text.string == fullText.substring(with: page.characterRange))
        }
        #expect(pages[0].characterRange.location == 0)
    }

    @Test func headingWithWhitespaceDifferenceSuppressesHeader() throws {
        let book = BookDocument(title: "T", author: nil, language: "zh", chapters: [
            Chapter(id: "c", title: "第一章 复杂性是什么", blocks: [
                .heading(level: 1, text: "第一章\u{3000}复杂性是什么"),
                longBody(),
            ])
        ])
        let pages = try #require(ChapterPager.paginate(book: book, context: context).first?.pages)
        #expect(pages[0].header == nil)
        #expect(pages[0].displaysChapterTitle)
    }

    @Test func unrelatedLeadingHeadingStillGetsDecorativeHeader() throws {
        let book = BookDocument(title: "T", author: nil, language: "zh", chapters: [
            Chapter(id: "c", title: "3 我的低谷", blocks: [
                .heading(level: 1, text: "三条原则"),
                longBody(),
            ])
        ])
        let pages = try #require(ChapterPager.paginate(book: book, context: context).first?.pages)
        #expect(pages[0].header?.title == "3 我的低谷")
        #expect(pages[0].displaysChapterTitle, "装饰标题也是章标题")
    }

    @Test func quoteBlockIsMoreClearlySeparatedFromBody() {
        #expect(ChapterPager.quoteRuleWidth >= 3, "左边线要比原来更明显")
        #expect(ChapterPager.quoteRuleOpacity >= 0.7, "左边线要更实")
        #expect(ChapterPager.quoteInkOpacity <= 0.65, "引文文字要更浅")
        #expect(ChapterPager.quoteRuleInset + ChapterPager.quoteRuleWidth < ChapterPager.quoteTextIndent)
        #expect(ChapterPager.quoteInkOpacity(for: .ink) < ChapterPager.quoteInkOpacity,
                "深色主题下引文墨色再弱一档，但仍保持可读对比度")
        #expect(ChapterPager.quoteInkOpacity(for: .original) == ChapterPager.quoteInkOpacity)
    }

    @Test func headingLevelsHaveDistinctSizes() throws {
        let book = BookDocument(title: "T", author: nil, language: "zh", chapters: [
            Chapter(id: "c", title: "C", blocks: (1...6).map { level in
                .heading(level: level, text: "标题\(level)")
            })
        ])
        let page = try #require(ChapterPager.paginate(book: book, context: context).first?.pages.first)
        let ns = page.text.string as NSString
        let sizes: [CGFloat] = try (1...6).map { level in
            let range = ns.range(of: "标题\(level)")
            let font = try #require(page.text.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)
            return font.pointSize
        }
        #expect(Set(sizes).count == 6, "h1–h6 字号应逐级不同，实际 \(sizes)")
        for index in 1..<sizes.count {
            #expect(sizes[index - 1] > sizes[index], "标题层级应逐级变小，实际 \(sizes)")
        }
    }
}
