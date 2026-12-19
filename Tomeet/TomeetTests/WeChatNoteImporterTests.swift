import Foundation
import Testing
@testable import Tomeet

@Suite("WeChat note importer")
struct WeChatNoteImporterTests {
    @Test func normalizeTrimsAndRejectsBlankText() {
        #expect(WeChatNoteImporter.normalize("  \n ") == nil)
        #expect(WeChatNoteImporter.normalize("  第一句\n\n\n第二句  ") == "第一句\n\n第二句")
        #expect(WeChatNoteImporter.normalize("a\r\nb\rc") == "a\nb\nc")
        #expect(WeChatNoteImporter.normalize("a\u{2028}b\u{2029}c\u{000B}d\u{000C}e") == "a\nb\nc\nd\ne")
        #expect(WeChatNoteImporter.normalize("a\u{2029}\u{2029}b") == "a\n\nb")
    }

    @Test func targetsPutPathBooksFirstAndDeDuplicateMatchedLibraryBooks() {
        let path = PathFixture.path(bookCount: 2)
        let matched = Book(title: "Book 1", author: "Author", format: .epub)
        let other = Book(title: "Other", author: "Someone", format: .epub)

        let targets = WeChatNoteImporter.targets(path: path, books: [matched, other])

        #expect(targets.count == 3)
        #expect(targets[0].title == "Book 1")
        #expect(targets[1].title == "Book 2")
        #expect(targets[2].title == "Other")
    }

    @Test func pathBookDraftCarriesKeyAndLibraryDraftDoesNot() {
        let date = Date(timeIntervalSince1970: 1_000)
        let pathDraft = WeChatNoteTarget
            .pathBook(key: "book-1", title: "Book 1")
            .draft(note: "idea", date: date)
        let libraryID = UUID()
        let libraryDraft = WeChatNoteTarget
            .libraryBook(id: libraryID, title: "Other")
            .draft(note: "idea", date: date)

        #expect(pathDraft.source == .wechat)
        #expect(pathDraft.pathBookKey == "book-1")
        #expect(pathDraft.bookTitle == "Book 1")
        #expect(libraryDraft.pathBookKey == nil)
        #expect(libraryDraft.bookID == libraryID)
    }

    @Test func targetsWithoutPathOnlyIncludeLibraryBooks() {
        let book = Book(title: "Other", author: "Someone", format: .epub)
        let targets = WeChatNoteImporter.targets(path: nil, books: [book])
        #expect(targets.count == 1)
        #expect(targets[0].title == "Other")
    }
}