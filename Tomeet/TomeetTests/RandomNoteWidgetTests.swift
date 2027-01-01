import Foundation
import SwiftData
import Testing
@testable import Tomeet

@Suite("Random note widget")
@MainActor
struct RandomNoteWidgetTests {
    private struct SeededGenerator: RandomNumberGenerator {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
        }

        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }

    private func makeNote(
        id: UUID = UUID(),
        text: String,
        bookTitle: String = "Book",
        kind: WidgetNoteKind = .reflection,
        color: WidgetNoteColor? = nil,
        date: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> WidgetNote {
        WidgetNote(id: id, text: text, bookTitle: bookTitle, kind: kind, color: color, date: date)
    }

    private func makeDefaults() -> UserDefaults {
        let name = "tomeet.widget.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: - 随机池

    @Test func eligiblePoolDropsBlankText() {
        let blank = makeNote(text: "  \n\t ")
        let highlight = makeNote(text: "有备注的高亮", kind: .highlight, color: .yellow)
        let reflection = makeNote(text: "读后感正文")

        let pool = WidgetNoteSelector.eligible([blank, highlight, reflection])
        #expect(pool.map(\.id) == [highlight.id, reflection.id])
    }

    @Test func pickNeverRepeatsExcludedNoteWhenPoolHasMultiple() {
        let current = makeNote(text: "当前这条")
        let otherA = makeNote(text: "另一条 A")
        let otherB = makeNote(text: "另一条 B")
        var rng = SeededGenerator(seed: 42)

        for _ in 0..<200 {
            let picked = WidgetNoteSelector.pick(from: [current, otherA, otherB], excluding: current.id, using: &rng)
            #expect(picked != nil)
            #expect(picked?.id != current.id)
        }
    }

    @Test func pickReturnsSoleNoteEvenWhenItIsExcluded() {
        let only = makeNote(text: "只有一条")
        var rng = SeededGenerator(seed: 7)
        let picked = WidgetNoteSelector.pick(from: [only], excluding: only.id, using: &rng)
        #expect(picked?.id == only.id)
    }

    @Test func pickReturnsNilForEmptyOrBlankPool() {
        var rng = SeededGenerator(seed: 1)
        #expect(WidgetNoteSelector.pick(from: [], excluding: nil, using: &rng) == nil)
        #expect(WidgetNoteSelector.pick(from: [makeNote(text: " \n ")], excluding: nil, using: &rng) == nil)
    }

    // MARK: - 持久化 / 刷新

    @Test func firstResolvePicksRandomAndPersistsSelection() {
        let defaults = makeDefaults()
        let a = makeNote(text: "A")
        let b = makeNote(text: "B")
        WidgetNoteSharedStore.saveNotes([a, b], to: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var rng = SeededGenerator(seed: 99)

        let picked = WidgetNoteSharedStore.resolveNote(now: now, defaults: defaults, using: &rng)

        #expect(picked != nil)
        #expect([a.id, b.id].contains(picked!.id))
        #expect(WidgetNoteSharedStore.loadSelectedID(from: defaults) == picked?.id)
        #expect(WidgetNoteSharedStore.loadNextRefreshAt(from: defaults) == now.addingTimeInterval(WidgetNoteSharedStore.refreshInterval))
    }

    @Test func rebuildBeforeRefreshKeepsPersistedSelection() {
        let defaults = makeDefaults()
        let a = makeNote(text: "A")
        let b = makeNote(text: "B")
        WidgetNoteSharedStore.saveNotes([a, b], to: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var rng = SeededGenerator(seed: 3)
        let first = WidgetNoteSharedStore.resolveNote(now: now, defaults: defaults, using: &rng)

        var otherRNG = SeededGenerator(seed: 4)
        let rebuilt = WidgetNoteSharedStore.resolveNote(now: now.addingTimeInterval(60), defaults: defaults, using: &otherRNG)

        #expect(rebuilt?.id == first?.id)
        #expect(WidgetNoteSharedStore.loadSelectedID(from: defaults) == first?.id)
    }

    @Test func refreshAfterIntervalPicksDifferentNoteAndPersists() {
        let defaults = makeDefaults()
        let a = makeNote(text: "A")
        let b = makeNote(text: "B")
        WidgetNoteSharedStore.saveNotes([a, b], to: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var rng = SeededGenerator(seed: 5)
        let first = WidgetNoteSharedStore.resolveNote(now: now, defaults: defaults, using: &rng)

        let refreshTime = now.addingTimeInterval(WidgetNoteSharedStore.refreshInterval + 1)
        var nextRNG = SeededGenerator(seed: 6)
        let refreshed = WidgetNoteSharedStore.resolveNote(now: refreshTime, defaults: defaults, using: &nextRNG)

        #expect(refreshed != nil)
        #expect(refreshed?.id != first?.id)
        #expect(WidgetNoteSharedStore.loadSelectedID(from: defaults) == refreshed?.id)
        #expect(WidgetNoteSharedStore.nextRefreshDate(now: refreshTime, defaults: defaults) == refreshTime.addingTimeInterval(WidgetNoteSharedStore.refreshInterval))
    }

    @Test func invalidSelectionFallsBackToRandom() {
        let defaults = makeDefaults()
        let a = makeNote(text: "A")
        let b = makeNote(text: "B")
        WidgetNoteSharedStore.saveNotes([a, b], to: defaults)
        WidgetNoteSharedStore.saveSelectedID(UUID(), to: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        WidgetNoteSharedStore.saveNextRefreshAt(now.addingTimeInterval(3_600), to: defaults)
        var rng = SeededGenerator(seed: 8)

        let picked = WidgetNoteSharedStore.resolveNote(now: now, defaults: defaults, using: &rng)

        #expect(picked != nil)
        #expect([a.id, b.id].contains(picked!.id))
        #expect(WidgetNoteSharedStore.loadSelectedID(from: defaults) == picked?.id)
    }

    @Test func shuffleChangesCurrentNoteAndRebuildShowsNewSelection() {
        let defaults = makeDefaults()
        let a = makeNote(text: "A")
        let b = makeNote(text: "B")
        WidgetNoteSharedStore.saveNotes([a, b], to: defaults)
        WidgetNoteSharedStore.saveSelectedID(a.id, to: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        WidgetNoteSharedStore.saveNextRefreshAt(now.addingTimeInterval(3_600), to: defaults)
        var rng = SeededGenerator(seed: 11)

        let shuffled = WidgetNoteSharedStore.shuffle(now: now, defaults: defaults, using: &rng)

        #expect(shuffled?.id == b.id)
        #expect(WidgetNoteSharedStore.loadSelectedID(from: defaults) == b.id)

        var rebuildRNG = SeededGenerator(seed: 12)
        let rebuilt = WidgetNoteSharedStore.resolveNote(now: now.addingTimeInterval(30), defaults: defaults, using: &rebuildRNG)
        #expect(rebuilt?.id == b.id)
    }

    @Test func shuffleWithSingleNoteKeepsIt() {
        let defaults = makeDefaults()
        let only = makeNote(text: "唯一一条")
        WidgetNoteSharedStore.saveNotes([only], to: defaults)
        WidgetNoteSharedStore.saveSelectedID(only.id, to: defaults)
        var rng = SeededGenerator(seed: 13)

        let shuffled = WidgetNoteSharedStore.shuffle(now: .now, defaults: defaults, using: &rng)
        #expect(shuffled?.id == only.id)
    }

    @Test func emptyPoolClearsSelectionAndReturnsNil() {
        let defaults = makeDefaults()
        WidgetNoteSharedStore.saveNotes([], to: defaults)
        WidgetNoteSharedStore.saveSelectedID(UUID(), to: defaults)
        WidgetNoteSharedStore.saveNextRefreshAt(Date().addingTimeInterval(3_600), to: defaults)

        let resolved = WidgetNoteSharedStore.resolveNote(now: .now, defaults: defaults)

        #expect(resolved == nil)
        #expect(WidgetNoteSharedStore.loadSelectedID(from: defaults) == nil)
        #expect(WidgetNoteSharedStore.loadNextRefreshAt(from: defaults) == nil)
    }

    @Test func storeRoundTripPreservesChineseFields() {
        let defaults = makeDefaults()
        let note = makeNote(
            text: "真正重要的东西，用眼睛是看不见的。",
            bookTitle: "小王子",
            kind: .highlight,
            color: .yellow
        )
        WidgetNoteSharedStore.saveNotes([note], to: defaults)
        #expect(WidgetNoteSharedStore.loadNotes(from: defaults) == [note])
    }

    // MARK: - 主库镜像

    private func makeMirrorContainer() throws -> ModelContainer {
        try ModelContainerFactory.make(isStoredInMemoryOnly: true)
    }

    @Test func mirrorIncludesOnlyNotesWithWrittenText() throws {
        let container = try makeMirrorContainer()
        let context = container.mainContext
        let book = Book(title: "活着", author: "余华", format: .epub)
        context.insert(book)
        let highlightDate = Date(timeIntervalSince1970: 1_700_000_100)
        let noNoteHighlightDate = Date(timeIntervalSince1970: 1_700_000_110)
        let blankNoteHighlightDate = Date(timeIntervalSince1970: 1_700_000_120)
        let blankHighlightDate = Date(timeIntervalSince1970: 1_700_000_130)
        let reflectionDate = Date(timeIntervalSince1970: 1_700_000_200)

        context.insert(Highlight(
            bookID: book.id,
            chapterIndex: 0,
            charOffset: 12,
            length: 4,
            color: .blue,
            text: "这是高亮原文",
            note: "  高亮里写下的备注  ",
            createdAt: highlightDate
        ))
        context.insert(Highlight(
            bookID: book.id,
            chapterIndex: 1,
            charOffset: 0,
            length: 2,
            color: .yellow,
            text: "没有备注的高亮",
            note: nil,
            createdAt: noNoteHighlightDate
        ))
        context.insert(Highlight(
            bookID: book.id,
            chapterIndex: 2,
            charOffset: 0,
            length: 2,
            color: .green,
            text: "空白备注高亮",
            note: " \n ",
            createdAt: blankNoteHighlightDate
        ))
        context.insert(Highlight(
            bookID: book.id,
            chapterIndex: 3,
            charOffset: 0,
            length: 2,
            color: .pink,
            text: "   \n ",
            note: " \t ",
            createdAt: blankHighlightDate
        ))
        context.insert(Reflection(
            date: reflectionDate,
            bookID: book.id,
            bookTitle: book.title,
            rating: 5,
            note: "  读后感正文  "
        ))
        context.insert(Reflection(
            date: reflectionDate.addingTimeInterval(10),
            bookID: book.id,
            bookTitle: book.title,
            rating: 3,
            note: "   "
        ))
        try context.save()

        let notes = try WidgetNoteMirror.snapshot(in: context)
        #expect(notes.count == 4)

        let highlights = notes.filter { $0.kind == .highlight }
        #expect(highlights.count == 3)

        let notedHighlight = try #require(highlights.first { $0.text == "高亮里写下的备注" })
        #expect(notedHighlight.bookTitle == "活着")
        #expect(notedHighlight.color == .blue)
        #expect(notedHighlight.date == highlightDate)
        #expect(notedHighlight.bookID == book.id)
        #expect(notedHighlight.chapterIndex == 0)
        #expect(notedHighlight.charOffset == 12)

        let noNoteHighlight = try #require(highlights.first { $0.text == "没有备注的高亮" })
        #expect(noNoteHighlight.bookTitle == "活着")
        #expect(noNoteHighlight.color == .yellow)
        #expect(noNoteHighlight.date == noNoteHighlightDate)

        let blankNoteHighlight = try #require(highlights.first { $0.text == "空白备注高亮" })
        #expect(blankNoteHighlight.bookTitle == "活着")
        #expect(blankNoteHighlight.color == .green)
        #expect(blankNoteHighlight.date == blankNoteHighlightDate)

        let reflectionNote = try #require(notes.first { $0.kind == .reflection })
        #expect(reflectionNote.text == "读后感正文")
        #expect(reflectionNote.bookTitle == "活着")
        #expect(reflectionNote.color == nil)
        #expect(reflectionNote.date == reflectionDate)
        #expect(reflectionNote.bookID == book.id)
        #expect(reflectionNote.chapterIndex == nil)
        #expect(reflectionNote.charOffset == nil)
    }

    @Test func mirrorEncodesOnlyDisplayAndNavigationFields() throws {
        let container = try makeMirrorContainer()
        let context = container.mainContext
        let book = Book(title: "小王子", author: "圣埃克苏佩里", format: .epub)
        context.insert(book)
        context.insert(Highlight(
            bookID: book.id,
            chapterIndex: 2,
            charOffset: 34,
            length: 4,
            color: .yellow,
            text: "这是高亮原文",
            note: "真正重要的东西，用眼睛是看不见的。"
        ))
        try context.save()

        let notes = try WidgetNoteMirror.snapshot(in: context)
        let data = try JSONEncoder().encode(notes)
        let objects = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let allowedKeys: Set<String> = [
            "id", "text", "bookTitle", "kind", "color", "date",
            "bookID", "chapterIndex", "charOffset"
        ]

        #expect(objects.count == 1)
        for object in objects {
            #expect(Set(object.keys).isSubset(of: allowedKeys))
            #expect(object["bookID"] as? String == book.id.uuidString)
            #expect(object["chapterIndex"] as? Int == 2)
            #expect(object["charOffset"] as? Int == 34)
        }
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("这是高亮原文"))
    }

    @Test func legacyMirrorJSONWithoutNavigationFieldsStillDecodes() throws {
        let id = UUID()
        let legacy = """
        [{"id":"\(id.uuidString)","text":"旧镜像","bookTitle":"书","kind":"highlight","date":1700000000}]
        """
        let notes = try JSONDecoder().decode([WidgetNote].self, from: Data(legacy.utf8))
        #expect(notes.count == 1)
        #expect(notes[0].id == id)
        #expect(notes[0].bookID == nil)
        #expect(notes[0].chapterIndex == nil)
        #expect(notes[0].charOffset == nil)
    }

    // MARK: - 点击跳转

    @Test func deepLinkRoundTripsForHighlightAndReflection() throws {
        let highlight = makeNote(text: "摘句", bookTitle: "小王子", kind: .highlight, color: .yellow)
        let reflection = makeNote(text: "感想", bookTitle: "活着", kind: .reflection)
        for note in [highlight, reflection] {
            let url = WidgetNoteDeepLink.url(for: note)
            #expect(url.scheme == "tomeet")
            #expect(WidgetNoteDeepLink.target(from: url) == WidgetNoteDeepLink.Target(kind: note.kind, id: note.id))
        }
    }

    @Test func deepLinkRejectsMalformedURLs() {
        let id = UUID()
        let bad = [
            "https://note?kind=highlight&id=\(id.uuidString)",
            "tomeet://book?kind=highlight&id=\(id.uuidString)",
            "tomeet://note?kind=bookmark&id=\(id.uuidString)",
            "tomeet://note?kind=highlight&id=not-a-uuid",
            "tomeet://note?kind=highlight",
        ]
        for raw in bad {
            let url = URL(string: raw)!
            #expect(WidgetNoteDeepLink.target(from: url) == nil, "\(raw)")
        }
    }

    @Test func routerResolvesHighlightToBookLocation() throws {
        let container = try makeMirrorContainer()
        let context = container.mainContext
        let book = Book(title: "小王子", author: "圣埃克苏佩里", format: .epub)
        context.insert(book)
        let highlight = Highlight(
            bookID: book.id,
            chapterIndex: 3,
            charOffset: 56,
            length: 4,
            color: .yellow,
            text: "原文",
            note: "高亮备注"
        )
        context.insert(highlight)
        try context.save()

        let url = URL(string: "tomeet://note?kind=highlight&id=\(highlight.id.uuidString)")!
        let destination = WidgetNoteRouter.destination(for: url, in: context)

        #expect(destination == .openBook(
            bookID: book.id,
            location: ReaderLocation(chapterIndex: 3, charOffset: 56)
        ))
    }

    @Test func routerResolvesReflectionToItsBook() throws {
        let container = try makeMirrorContainer()
        let context = container.mainContext
        let book = Book(title: "活着", author: "余华", format: .epub)
        context.insert(book)
        let reflection = Reflection(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            bookID: book.id,
            bookTitle: book.title,
            rating: 5,
            note: "读后感"
        )
        context.insert(reflection)
        try context.save()

        let url = URL(string: "tomeet://note?kind=reflection&id=\(reflection.id.uuidString)")!
        let destination = WidgetNoteRouter.destination(for: url, in: context)

        #expect(destination == .openBook(bookID: book.id, location: nil))
    }

    @Test func routerFallsBackToNoteTabWhenNoteOrBookMissing() throws {
        let container = try makeMirrorContainer()
        let context = container.mainContext
        let book = Book(title: "活着", author: "余华", format: .epub)
        context.insert(book)
        let orphan = Reflection(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            bookID: UUID(),
            bookTitle: "已删除的书",
            rating: nil,
            note: "孤立的读后感"
        )
        context.insert(orphan)
        try context.save()

        let missingNoteURL = URL(string: "tomeet://note?kind=highlight&id=\(UUID().uuidString)")!
        #expect(WidgetNoteRouter.destination(for: missingNoteURL, in: context) == .noteTab)

        let orphanURL = URL(string: "tomeet://note?kind=reflection&id=\(orphan.id.uuidString)")!
        #expect(WidgetNoteRouter.destination(for: orphanURL, in: context) == .noteTab)

        let foreignURL = URL(string: "https://example.com/note?id=\(UUID().uuidString)")!
        #expect(WidgetNoteRouter.destination(for: foreignURL, in: context) == .none)
    }

    @Test func syncWritesMirrorAndTracksDeletion() throws {
        let container = try makeMirrorContainer()
        let context = container.mainContext
        let defaults = makeDefaults()
        let book = Book(title: "A Room with a View", author: "E. M. Forster", format: .epub)
        context.insert(book)
        let reflection = Reflection(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            bookID: book.id,
            bookTitle: book.title,
            rating: 4,
            note: "A quieter novel than I expected."
        )
        let highlight = Highlight(
            bookID: book.id,
            chapterIndex: 0,
            charOffset: 0,
            length: 4,
            color: .pink,
            text: "Quote",
            note: "Highlight note"
        )
        context.insert(reflection)
        context.insert(highlight)
        try context.save()

        let first = try WidgetNoteMirror.sync(in: context, defaults: defaults, reloadWidgets: false)
        #expect(first.count == 2)
        #expect(WidgetNoteSharedStore.loadNotes(from: defaults) == first)

        context.delete(reflection)
        try context.save()
        let afterDelete = try WidgetNoteMirror.sync(in: context, defaults: defaults, reloadWidgets: false)
        #expect(afterDelete.map(\.id) == [highlight.id])
        #expect(WidgetNoteSharedStore.loadNotes(from: defaults).map(\.id) == [highlight.id])
    }

    @Test func inMemoryMirrorCanDriveSelectionAfterSync() throws {
        let container = try makeMirrorContainer()
        let context = container.mainContext
        let defaults = makeDefaults()
        let book = Book(title: "Book", author: "Author", format: .epub)
        context.insert(book)
        context.insert(Reflection(
            date: Date(timeIntervalSince1970: 1_700_000_100),
            bookID: book.id,
            bookTitle: book.title,
            rating: nil,
            note: "Second"
        ))
        context.insert(Reflection(
            date: Date(timeIntervalSince1970: 1_700_000_200),
            bookID: book.id,
            bookTitle: book.title,
            rating: nil,
            note: "First"
        ))
        try context.save()

        let notes = try WidgetNoteMirror.sync(in: context, defaults: defaults, reloadWidgets: false)
        #expect(notes.map(\.text) == ["First", "Second"])
        WidgetNoteSharedStore.saveSelectedID(notes[0].id, to: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        WidgetNoteSharedStore.saveNextRefreshAt(now.addingTimeInterval(3_600), to: defaults)
        var rng = SeededGenerator(seed: 21)
        let shuffled = WidgetNoteSharedStore.shuffle(now: now, defaults: defaults, using: &rng)
        #expect(shuffled?.id == notes[1].id)
    }
}
