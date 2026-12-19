import Foundation

enum WeChatNoteTarget: Hashable, Identifiable, Sendable {
    case pathBook(key: String, title: String)
    case libraryBook(id: UUID, title: String)

    var id: String {
        switch self {
        case let .pathBook(key, _): "path:\(key)"
        case let .libraryBook(id, _): "book:\(id.uuidString)"
        }
    }

    var title: String {
        switch self {
        case let .pathBook(_, title): title
        case let .libraryBook(_, title): title
        }
    }

    func draft(note: String, date: Date) -> ReflectionDraft {
        switch self {
        case let .pathBook(key, title):
            ReflectionDraft(
                bookID: UUID(),
                bookTitle: title,
                rating: nil,
                note: note,
                date: date,
                source: .wechat,
                pathBookKey: key
            )
        case let .libraryBook(id, title):
            ReflectionDraft(
                bookID: id,
                bookTitle: title,
                rating: nil,
                note: note,
                date: date,
                source: .wechat
            )
        }
    }
}

enum WeChatNoteImporter {
    static func normalize(_ raw: String) -> String? {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\u{000B}", with: "\n")
            .replacingOccurrences(of: "\u{000C}", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var collapsed: [String] = []
        for line in lines {
            if line.isEmpty, collapsed.last?.isEmpty == true {
                continue
            }
            collapsed.append(line)
        }
        let normalized = collapsed
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    static func targets(path: PathDefinition?, books: [Book]) -> [WeChatNoteTarget] {
        var targets: [WeChatNoteTarget] = []
        let matchedIDs = Set(
            path?.books.compactMap { PathBookMatcher.book(for: $0, in: books)?.id } ?? []
        )
        if let path {
            targets += path.books.map { .pathBook(key: $0.key, title: $0.title) }
        }
        targets += books
            .filter { !matchedIDs.contains($0.id) }
            .map { .libraryBook(id: $0.id, title: $0.title) }
        return targets
    }
}