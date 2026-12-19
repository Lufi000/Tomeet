import Foundation

enum NoteSource: String, CaseIterable, Sendable {
    case highlight
    case reflection
    case wechat

    var displayName: String {
        switch self {
        case .highlight: "Highlight"
        case .reflection: "Reflection"
        case .wechat: "WeChat"
        }
    }
}

struct NoteEntry: Identifiable, Equatable, Sendable {
    let id: String
    let bookID: UUID
    let bookTitle: String
    let pathBookKey: String?
    let date: Date
    let source: NoteSource
    let quote: String?
    let thought: String?
}

struct NoteBookGroup: Identifiable, Equatable, Sendable {
    let id: String
    let bookTitle: String
    let entries: [NoteEntry]
}

enum NoteAggregator {
    static func entries(
        highlights: [Highlight],
        reflections: [Reflection],
        books: [Book]
    ) -> [NoteEntry] {
        // 循环写入：重复的 `Book.id` 不会像 `uniqueKeysWithValues:` 那样崩。
        var titles: [UUID: String] = [:]
        for book in books {
            titles[book.id] = book.title
        }
        let highlightEntries = highlights.map { highlight in
            NoteEntry(
                id: "highlight-\(highlight.id.uuidString)",
                bookID: highlight.bookID,
                bookTitle: titles[highlight.bookID] ?? "Unknown book",
                pathBookKey: nil,
                date: highlight.createdAt,
                source: .highlight,
                quote: highlight.text,
                thought: nilIfBlank(highlight.note)
            )
        }
        let reflectionEntries = reflections
            .filter { !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { reflection in
                NoteEntry(
                    id: "reflection-\(reflection.id.uuidString)",
                    bookID: reflection.bookID,
                    bookTitle: reflection.bookTitle,
                    pathBookKey: reflection.pathBookKey,
                    date: reflection.date,
                    source: reflection.source,
                    quote: nil,
                    thought: reflection.note
                )
            }
        return (highlightEntries + reflectionEntries)
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// 把能匹配到路径书的条目补上 `pathBookKey`，让高亮、Journal 想法和外来的微信笔记落到同一组。
    static func resolvingPathKeys(
        _ entries: [NoteEntry],
        paths: [PathDefinition],
        books: [Book]
    ) -> [NoteEntry] {
        var keysByBookID: [UUID: String] = [:]
        for path in paths {
            for definition in path.books {
                if let book = PathBookMatcher.book(for: definition, in: books) {
                    keysByBookID[book.id] = definition.key
                }
            }
        }
        return entries.map { entry in
            guard entry.pathBookKey == nil, let key = keysByBookID[entry.bookID] else {
                return entry
            }
            return NoteEntry(
                id: entry.id,
                bookID: entry.bookID,
                bookTitle: entry.bookTitle,
                pathBookKey: key,
                date: entry.date,
                source: entry.source,
                quote: entry.quote,
                thought: entry.thought
            )
        }
    }

    static func filter(_ entries: [NoteEntry], for path: PathDefinition, books: [Book]) -> [NoteEntry] {
        let pathKeys = Set(path.books.map(\.key))
        let matchedBookIDs = Set(
            path.books.compactMap { PathBookMatcher.book(for: $0, in: books)?.id }
        )
        let normalizedTitles = Set(path.books.map { BookImporter.normalize($0.title) })
        return entries.filter { entry in
            if let key = entry.pathBookKey, pathKeys.contains(key) {
                return true
            }
            if matchedBookIDs.contains(entry.bookID) {
                return true
            }
            // 带别的路径 key 的笔记只能靠「同一本书」进来，不能只靠标题 —— 否则同名不同作者的书会串路径
            if entry.pathBookKey != nil {
                return false
            }
            return normalizedTitles.contains(BookImporter.normalize(entry.bookTitle))
        }
    }

    static func groupedByBook(_ entries: [NoteEntry]) -> [NoteBookGroup] {
        var order: [String] = []
        var grouped: [String: [NoteEntry]] = [:]
        for entry in entries {
            let key = entry.pathBookKey.map { "path:\($0)" } ?? "book:\(entry.bookID.uuidString)"
            if grouped[key] == nil {
                order.append(key)
            }
            grouped[key, default: []].append(entry)
        }
        return order.compactMap { key in
            guard let entries = grouped[key], let first = entries.first else { return nil }
            return NoteBookGroup(id: key, bookTitle: first.bookTitle, entries: entries)
        }
    }

    private static func nilIfBlank(_ value: String?) -> String? {
        guard let value,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }
}