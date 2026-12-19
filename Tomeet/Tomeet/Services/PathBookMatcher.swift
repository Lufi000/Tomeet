import Foundation

enum PathBookMatcher {
    static func book(for definition: PathBookDefinition, in books: [Book]) -> Book? {
        if let catalogID = definition.catalogID,
           let match = books.first(where: { $0.catalogID == catalogID }) {
            return match
        }
        let title = BookImporter.normalize(definition.title)
        let author = BookImporter.normalize(definition.author)
        return books.first { book in
            guard BookImporter.normalize(book.title) == title else { return false }
            let bookAuthor = BookImporter.normalize(book.author)
            return author.isEmpty || bookAuthor.isEmpty || bookAuthor == author
        }
    }
}