import Foundation
import SwiftData
import WidgetKit

/// 把主库里的笔记投影成小组件可读的最小镜像。
/// 只读主 SwiftData 容器、只写 App Group 共享存储，不改 schema / 迁移 / SeedData。
@MainActor
enum WidgetNoteMirror {
    static func snapshot(in context: ModelContext) throws -> [WidgetNote] {
        let highlights = try context.fetch(FetchDescriptor<Highlight>())
        let reflections = try context.fetch(FetchDescriptor<Reflection>())
        let books = try context.fetch(FetchDescriptor<Book>())

        let titles = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0.title) })
        let reflectionTitles = Dictionary(
            reflections.map { ($0.bookID, $0.bookTitle) },
            uniquingKeysWith: { first, _ in first }
        )
        let unknownTitle = String(localized: "Unknown Book")

        var notes: [WidgetNote] = []

        for highlight in highlights {
            let note = trimmed(highlight.note)
            let text = note.isEmpty ? trimmed(highlight.text) : note
            guard !text.isEmpty else { continue }
            let title = titles[highlight.bookID] ?? reflectionTitles[highlight.bookID] ?? unknownTitle
            notes.append(WidgetNote(
                id: highlight.id,
                text: text,
                bookTitle: title,
                kind: .highlight,
                color: WidgetNoteColor(rawValue: highlight.color.rawValue),
                date: highlight.createdAt,
                bookID: highlight.bookID,
                chapterIndex: highlight.chapterIndex,
                charOffset: highlight.charOffset
            ))
        }

        for reflection in reflections {
            let note = trimmed(reflection.note)
            guard !note.isEmpty else { continue }
            let storedTitle = trimmed(reflection.bookTitle)
            let title = storedTitle.isEmpty
                ? (titles[reflection.bookID] ?? unknownTitle)
                : storedTitle
            notes.append(WidgetNote(
                id: reflection.id,
                text: note,
                bookTitle: title,
                kind: .reflection,
                color: nil,
                date: reflection.date,
                bookID: reflection.bookID
            ))
        }

        return notes.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    @discardableResult
    static func sync(
        in context: ModelContext,
        defaults: UserDefaults = WidgetNoteSharedStore.sharedDefaults,
        reloadWidgets: Bool = true
    ) throws -> [WidgetNote] {
        let notes = try snapshot(in: context)
        guard let data = try? JSONEncoder().encode(notes) else { return notes }
        guard defaults.data(forKey: WidgetNoteSharedStore.notesKey) != data else {
            return notes
        }
        defaults.set(data, forKey: WidgetNoteSharedStore.notesKey)
        if reloadWidgets {
            WidgetCenter.shared.reloadTimelines(ofKind: TomeetWidgetKind.randomNote)
        }
        return notes
    }

    /// Store 保存后的同步钩子。内存测试库不碰真实 App Group。
    static func syncIfPersistent(in context: ModelContext) {
        guard !context.container.configurations.allSatisfy(\.isStoredInMemoryOnly) else { return }
        _ = try? sync(in: context)
    }

    private static func trimmed(_ value: String?) -> String {
        guard let value else { return "" }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
