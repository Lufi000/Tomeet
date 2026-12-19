import Foundation
import Testing
@testable import Tomeet

@Suite("Path book matcher")
struct PathBookMatcherTests {
    private func definition(catalogID: String? = nil, title: String = "Money", author: String = "Morgan") -> PathBookDefinition {
        PathBookDefinition(
            key: "money-01",
            catalogID: catalogID,
            title: title,
            author: author,
            role: .foundation,
            whyNow: "Because",
            preQuestions: ["Question"],
            keyChapters: ["All"],
            postCheck: ["Check"],
            bridgeFromPrev: nil,
            bridgeToNext: nil
        )
    }

    @Test func catalogIDWinsEvenWhenTitleDiffers() {
        let book = Book(title: "Different Title", author: "Someone", format: .epub, catalogID: "catalog-1")
        let match = PathBookMatcher.book(for: definition(catalogID: "catalog-1"), in: [book])
        #expect(match?.id == book.id)
    }

    @Test func titleAndAuthorMatchNormalizesWhitespaceAndCase() {
        let book = Book(title: "  money ", author: "MORGAN", format: .epub)
        let match = PathBookMatcher.book(for: definition(), in: [book])
        #expect(match?.id == book.id)
    }

    @Test func sameTitleDifferentAuthorDoesNotMatch() {
        let book = Book(title: "Money", author: "Someone Else", format: .epub)
        #expect(PathBookMatcher.book(for: definition(), in: [book]) == nil)
    }

    @Test func noMatchReturnsNil() {
        let book = Book(title: "Other", author: "Author", format: .epub)
        #expect(PathBookMatcher.book(for: definition(), in: [book]) == nil)
    }
}