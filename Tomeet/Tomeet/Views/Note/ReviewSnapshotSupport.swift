#if DEBUG
import Foundation
import SwiftData

/// 仅供截图验证：
/// - `--ui-snapshot-note-fixtures` 幂等写入演示高亮 / 读后感（含一条无备注高亮）。
/// - `--ui-snapshot-note-mode=list|cards` 强制展示模式并写回 UserDefaults（可顺手验证持久化）。
/// - `--ui-snapshot-review=back|back-missing|progress|finished` 直接推进复习状态。
enum ReviewSnapshotSupport {
    private static let fixturesFlag = "--ui-snapshot-note-fixtures"
    private static let modePrefix = "--ui-snapshot-note-mode="
    private static let reviewPrefix = "--ui-snapshot-review="

    static var wantsFixtures: Bool {
        ProcessInfo.processInfo.arguments.contains(fixturesFlag)
    }

    static func displayModeArgument() -> NoteDisplayMode? {
        guard let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(modePrefix) }) else {
            return nil
        }
        return NoteDisplayMode(rawValue: String(arg.dropFirst(modePrefix.count)))
    }

    static func reviewArgument() -> String? {
        guard let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix(reviewPrefix) }) else {
            return nil
        }
        return String(arg.dropFirst(reviewPrefix.count))
    }

    @MainActor
    @discardableResult
    static func seedFixturesIfNeeded(in context: ModelContext, books: [Book]) throws -> Bool {
        guard let pride = books.first(where: { $0.title.contains("Pride and Prejudice") }) ?? books.first else {
            return false
        }
        let room = books.first(where: { $0.title.contains("A Room with a View") })
            ?? books.dropFirst().first
            ?? pride

        let existingHighlights = try context.fetch(FetchDescriptor<Highlight>())
        let existingReflections = try context.fetch(FetchDescriptor<Reflection>())
        let existingHighlightTexts = Set(existingHighlights.map(\.text))
        let existingReflectionNotes = Set(existingReflections.map(\.note))

        let now = Date.now
        var inserted = false

        func addHighlight(
            book: Book,
            chapterIndex: Int,
            charOffset: Int,
            color: HighlightColor,
            text: String,
            note: String,
            age: TimeInterval
        ) {
            guard !existingHighlightTexts.contains(text) else { return }
            let highlight = Highlight(
                bookID: book.id,
                chapterIndex: chapterIndex,
                charOffset: charOffset,
                length: text.utf16.count,
                color: color,
                text: text,
                note: note,
                createdAt: now.addingTimeInterval(-age)
            )
            context.insert(highlight)
            inserted = true
        }

        func addReflection(book: Book, rating: Int, note: String, age: TimeInterval) {
            guard !existingReflectionNotes.contains(note) else { return }
            let reflection = Reflection(
                date: now.addingTimeInterval(-age),
                bookID: book.id,
                bookTitle: book.title,
                rating: rating,
                note: note
            )
            context.insert(reflection)
            inserted = true
        }

        addHighlight(
            book: pride,
            chapterIndex: 0,
            charOffset: 120,
            color: .yellow,
            text: "It is a truth universally acknowledged, that a single man in possession of a good fortune, must be in want of a wife.",
            note: "Opening irony: marriage is framed as a market transaction, not a romance.",
            age: 60
        )
        addHighlight(
            book: pride,
            chapterIndex: 0,
            charOffset: 420,
            color: .blue,
            text: "Vanity and pride are different things, though the words are often used synonymously.",
            note: "Darcy's arc moves from pride to self-awareness — the novel's real subject.",
            age: 120
        )
        addHighlight(
            book: pride,
            chapterIndex: 0,
            charOffset: 260,
            color: .pink,
            text: "A lady's imagination is very rapid; it jumps from admiration to love, from love to matrimony in a moment.",
            note: "",
            age: 150
        )
        addReflection(
            book: pride,
            rating: 5,
            note: "Read as a comedy of manners, but the sharpest edge is economic: every marriage plot is also a negotiation over property and security.",
            age: 180
        )
        addHighlight(
            book: room,
            chapterIndex: 0,
            charOffset: 80,
            color: .green,
            text: "We cast a shadow on something wherever we stand.",
            note: "Forster's theme in one line: honesty about one's own shadow is the beginning of freedom.",
            age: 240
        )
        addReflection(
            book: room,
            rating: 4,
            note: "A quieter novel than I expected; its real tension is between social convention and the courage to feel.",
            age: 300
        )

        if inserted {
            try context.save()
            WidgetNoteMirror.syncIfPersistent(in: context)
        }
        return inserted
    }
}
#endif
