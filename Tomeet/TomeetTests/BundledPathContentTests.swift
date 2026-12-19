import Foundation
import Testing
@testable import Tomeet

@Suite("Bundled path content")
struct BundledPathContentTests {
    @Test func financePathHasFourWeeklyBooksAndScaffolding() throws {
        let catalog = try PathCatalogLoader.load()
        let direction = try #require(catalog.directions.first { $0.id == "finance" })
        let path = try #require(direction.paths.first { $0.id == "finance-basics" })

        #expect(path.version == 1)
        #expect(path.weeks == 4)
        #expect(path.books.count == 4)
        #expect(Set(path.books.map(\.role)) == Set(PathBookRole.allCases))

        for book in path.books {
            #expect(!book.title.isEmpty)
            #expect(!book.author.isEmpty)
            #expect(!book.whyNow.isEmpty)
            #expect(book.preQuestions.count >= 2)
            #expect(!book.postCheck.isEmpty)
            #expect(!book.keyChapters.isEmpty)
        }
    }
}