import Foundation
import Testing
@testable import Tomeet

@Suite("Path catalog")
struct PathCatalogTests {
    private func makeCatalog(weeks: Int = 2, bookCount: Int = 2, bookKey: String = "book-1") -> PathCatalog {
        PathCatalog(
            catalogVersion: "test-1",
            directions: [
                DirectionDefinition(
                    id: "finance",
                    title: "Finance",
                    subtitle: "Money",
                    paths: [
                        PathDefinition(
                            id: "finance-basics",
                            directionID: "finance",
                            title: "Finance Basics",
                            promise: "Four weeks",
                            weeks: weeks,
                            version: 1,
                            books: (1...bookCount).map { index in
                                PathBookDefinition(
                                    key: index == 1 ? bookKey : "book-\(index)",
                                    catalogID: nil,
                                    title: "Book \(index)",
                                    author: "Author",
                                    role: .foundation,
                                    whyNow: "Because",
                                    preQuestions: ["Question"],
                                    keyChapters: ["All"],
                                    postCheck: ["Check"],
                                    bridgeFromPrev: nil,
                                    bridgeToNext: nil
                                )
                            }
                        )
                    ]
                )
            ]
        )
    }

    @Test func validCatalogPasses() throws {
        let catalog = try makeCatalog().validated()
        #expect(catalog.directions.count == 1)
    }

    @Test func weeksMustEqualBookCount() {
        #expect(throws: PathCatalogValidationError.self) {
            try makeCatalog(weeks: 4, bookCount: 2).validated()
        }
    }

    @Test func duplicateBookKeyIsRejected() {
        #expect(throws: PathCatalogValidationError.self) {
            try makeCatalog(bookCount: 2, bookKey: "book-2").validated()
        }
    }

    @Test func emptyWhyNowIsRejected() {
        var catalog = makeCatalog()
        let path = catalog.directions[0].paths[0]
        let broken = PathBookDefinition(
            key: path.books[0].key,
            catalogID: nil,
            title: path.books[0].title,
            author: path.books[0].author,
            role: path.books[0].role,
            whyNow: "  ",
            preQuestions: path.books[0].preQuestions,
            keyChapters: path.books[0].keyChapters,
            postCheck: path.books[0].postCheck,
            bridgeFromPrev: nil,
            bridgeToNext: nil
        )
        catalog = PathCatalog(
            catalogVersion: catalog.catalogVersion,
            directions: [
                DirectionDefinition(
                    id: "finance",
                    title: "Finance",
                    subtitle: "Money",
                    paths: [
                        PathDefinition(
                            id: path.id,
                            directionID: path.directionID,
                            title: path.title,
                            promise: path.promise,
                            weeks: 1,
                            version: path.version,
                            books: [broken]
                        )
                    ]
                )
            ]
        )
        #expect(throws: PathCatalogValidationError.self) {
            try catalog.validated()
        }
    }

    @Test func decodeReportsMalformedJSON() {
        let broken = Data("{\"catalogVersion\":".utf8)
        #expect(throws: PathCatalogLoader.LoadError.self) {
            try PathCatalogLoader.decode(broken)
        }
    }
}