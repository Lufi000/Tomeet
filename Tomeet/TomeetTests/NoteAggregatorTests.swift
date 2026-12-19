import Foundation
import SwiftData
import Testing
@testable import Tomeet

@Suite("Note aggregation")
@MainActor
struct NoteAggregatorTests {
    // ModelContext 不持有其 ModelContainer；局部 container 释放后 fetch 会崩溃，这里保持强引用。
    private static var retainedContainers: [ModelContainer] = []

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.make(isStoredInMemoryOnly: true)
        Self.retainedContainers.append(container)
        return container.mainContext
    }

    @Test func highlightsAndWrittenNotesBecomeEntriesAndRatingOnlyReflectionsAreSkipped() {
        let bookID = UUID()
        let book = Book(id: bookID, title: "Money", author: "Morgan", format: .epub)
        let highlight = Highlight(
            bookID: bookID,
            chapterIndex: 0,
            charOffset: 0,
            length: 5,
            text: "quote",
            note: "thought",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let ratingOnly = Reflection(
            date: Date(timeIntervalSince1970: 2_000),
            bookID: bookID,
            bookTitle: "Money",
            rating: 4,
            note: "   "
        )
        let written = Reflection(
            date: Date(timeIntervalSince1970: 3_000),
            bookID: bookID,
            bookTitle: "Money",
            rating: nil,
            note: "idea"
        )

        let entries = NoteAggregator.entries(
            highlights: [highlight],
            reflections: [ratingOnly, written],
            books: [book]
        )

        #expect(entries.count == 2)
        #expect(entries[0].source == .reflection)
        #expect(entries[0].thought == "idea")
        #expect(entries[1].source == .highlight)
        #expect(entries[1].quote == "quote")
        #expect(entries[1].thought == "thought")
    }

    @Test func externalPathNotesGroupOnceByPathBookKey() {
        let first = Reflection(
            date: Date(timeIntervalSince1970: 1_000),
            bookID: UUID(),
            bookTitle: "金钱心理学",
            rating: nil,
            note: "第一次粘贴",
            source: .wechat,
            pathBookKey: "finance-02-psychology"
        )
        let second = Reflection(
            date: Date(timeIntervalSince1970: 2_000),
            bookID: UUID(),
            bookTitle: "金钱心理学",
            rating: nil,
            note: "第二次粘贴",
            source: .wechat,
            pathBookKey: "finance-02-psychology"
        )

        let entries = NoteAggregator.entries(highlights: [], reflections: [first, second], books: [])
        let groups = NoteAggregator.groupedByBook(entries)

        #expect(groups.count == 1)
        #expect(groups[0].bookTitle == "金钱心理学")
        #expect(groups[0].entries.count == 2)
    }

    @Test func pathFilterMatchesPathKeyMatchedBookAndTitleFallback() throws {
        let path = PathFixture.path(bookCount: 2)
        let matchedBook = Book(title: "Book 1", author: "Author", format: .epub)
        let entries = [
            NoteEntry(
                id: "path",
                bookID: UUID(),
                bookTitle: "金钱心理学",
                pathBookKey: "book-2",
                date: .now,
                source: .wechat,
                quote: nil,
                thought: "from path key"
            ),
            NoteEntry(
                id: "matched",
                bookID: matchedBook.id,
                bookTitle: matchedBook.title,
                pathBookKey: nil,
                date: .now,
                source: .highlight,
                quote: "quote",
                thought: nil
            ),
            NoteEntry(
                id: "title",
                bookID: UUID(),
                bookTitle: "Book 2",
                pathBookKey: nil,
                date: .now,
                source: .reflection,
                quote: nil,
                thought: "title fallback"
            ),
            NoteEntry(
                id: "unrelated",
                bookID: UUID(),
                bookTitle: "Unrelated",
                pathBookKey: nil,
                date: .now,
                source: .reflection,
                quote: nil,
                thought: "not in path"
            ),
        ]

        let filtered = NoteAggregator.filter(entries, for: path, books: [matchedBook])

        #expect(Set(filtered.map(\.id)) == Set(["path", "matched", "title"]))
    }

    @Test func pathFilterFallsBackToBookMatchWhenKeyBelongsToAnotherPath() {
        let path = PathFixture.path(bookCount: 2)
        let matchedBook = Book(title: "Book 1", author: "Author", format: .epub)
        let entry = NoteEntry(
            id: "foreign-key-matched-book",
            bookID: matchedBook.id,
            bookTitle: "A Different Title",
            pathBookKey: "other-path-key",
            date: .now,
            source: .wechat,
            quote: nil,
            thought: "key from another path"
        )

        let filtered = NoteAggregator.filter([entry], for: path, books: [matchedBook])

        #expect(filtered.map(\.id) == ["foreign-key-matched-book"])
    }

    @Test func pathFilterExcludesForeignKeyWhenOnlyTitleMatches() {
        let path = PathFixture.path(bookCount: 2)
        let entry = NoteEntry(
            id: "foreign-key-title-only",
            bookID: UUID(),
            bookTitle: "Book 1",
            pathBookKey: "other-path-key",
            date: .now,
            source: .wechat,
            quote: nil,
            thought: "same title, different book"
        )

        let filtered = NoteAggregator.filter([entry], for: path, books: [])

        #expect(filtered.isEmpty)
    }

    @Test func pathFilterExcludesForeignKeyWhenBookMatchesNothing() {
        let path = PathFixture.path(bookCount: 2)
        let entry = NoteEntry(
            id: "foreign-key-unmatched-book",
            bookID: UUID(),
            bookTitle: "Unrelated",
            pathBookKey: "other-path-key",
            date: .now,
            source: .wechat,
            quote: nil,
            thought: "not in this path"
        )

        let filtered = NoteAggregator.filter([entry], for: path, books: [])

        #expect(filtered.isEmpty)
    }

    @Test func resolvingPathKeysMergesLibraryHighlightWithPathReflection() {
        let book = Book(title: "Book 1", author: "Author", format: .epub)
        let highlight = Highlight(
            bookID: book.id,
            chapterIndex: 0,
            charOffset: 0,
            length: 5,
            text: "quote",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let reflection = Reflection(
            date: Date(timeIntervalSince1970: 2_000),
            bookID: book.id,
            bookTitle: book.title,
            rating: nil,
            note: "thought",
            pathBookKey: "book-1"
        )
        let entries = NoteAggregator.entries(
            highlights: [highlight],
            reflections: [reflection],
            books: [book]
        )

        let resolved = NoteAggregator.resolvingPathKeys(
            entries,
            paths: [PathFixture.path(bookCount: 2)],
            books: [book]
        )
        let groups = NoteAggregator.groupedByBook(resolved)

        #expect(resolved.allSatisfy { $0.pathBookKey == "book-1" })
        #expect(groups.count == 1)
        #expect(groups[0].entries.count == 2)
        #expect(Set(groups[0].entries.map(\.source)) == Set([.highlight, .reflection]))
    }

    @Test func resolvingPathKeysLeavesUnrelatedBooksUnchanged() {
        let unmatched = Book(title: "Unrelated", author: "Someone", format: .epub)
        let entries = NoteAggregator.entries(
            highlights: [],
            reflections: [
                Reflection(
                    date: .now,
                    bookID: unmatched.id,
                    bookTitle: unmatched.title,
                    rating: nil,
                    note: "not in a path"
                )
            ],
            books: [unmatched]
        )

        let resolved = NoteAggregator.resolvingPathKeys(
            entries,
            paths: [PathFixture.path(bookCount: 2)],
            books: [unmatched]
        )

        #expect(resolved == entries)
        #expect(resolved[0].pathBookKey == nil)
    }

    @Test func repositoryReturnsNotesNewestFirst() throws {
        let context = try makeContext()
        let book = Book(title: "Money", author: "Morgan", format: .epub)
        context.insert(book)
        context.insert(
            Highlight(
                bookID: book.id,
                chapterIndex: 0,
                charOffset: 0,
                length: 5,
                text: "older",
                createdAt: Date(timeIntervalSince1970: 1_000)
            )
        )
        context.insert(
            Reflection(
                date: Date(timeIntervalSince1970: 2_000),
                bookID: book.id,
                bookTitle: book.title,
                rating: nil,
                note: "newer"
            )
        )
        try context.save()

        let notes = try ReadingRepository(context: context).notes()

        #expect(notes.map(\.thought) == ["newer", nil])
        #expect(notes.map(\.quote) == [nil, "older"])
    }
}