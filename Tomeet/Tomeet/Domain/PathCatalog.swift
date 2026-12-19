import Foundation

struct PathCatalog: Decodable, Equatable, Sendable {
    let catalogVersion: String
    let directions: [DirectionDefinition]

    func validated() throws -> PathCatalog {
        guard !directions.isEmpty else {
            throw PathCatalogValidationError(kind: .emptyDirections)
        }
        var directionIDs = Set<String>()
        var pathIDs = Set<String>()
        for direction in directions {
            guard directionIDs.insert(direction.id).inserted else {
                throw PathCatalogValidationError(kind: .duplicateDirectionID(direction.id))
            }
            for path in direction.paths {
                guard pathIDs.insert(path.id).inserted else {
                    throw PathCatalogValidationError(kind: .duplicatePathID(path.id))
                }
                guard path.directionID == direction.id else {
                    throw PathCatalogValidationError(
                        kind: .directionMismatch(pathID: path.id, directionID: path.directionID)
                    )
                }
                guard path.weeks == path.books.count else {
                    throw PathCatalogValidationError(
                        kind: .pathWeekMismatch(pathID: path.id, weeks: path.weeks, bookCount: path.books.count)
                    )
                }
                var bookKeys = Set<String>()
                for book in path.books {
                    guard bookKeys.insert(book.key).inserted else {
                        throw PathCatalogValidationError(kind: .duplicateBookKey(pathID: path.id, key: book.key))
                    }
                    let fields = [
                        ("key", book.key),
                        ("title", book.title),
                        ("author", book.author),
                        ("whyNow", book.whyNow),
                    ]
                    for (field, value) in fields
                    where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        throw PathCatalogValidationError(
                            kind: .emptyBookField(pathID: path.id, key: book.key, field: field)
                        )
                    }
                    guard !book.preQuestions.isEmpty, !book.postCheck.isEmpty else {
                        throw PathCatalogValidationError(
                            kind: .emptyBookField(pathID: path.id, key: book.key, field: "questions")
                        )
                    }
                }
            }
        }
        return self
    }
}

struct DirectionDefinition: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let paths: [PathDefinition]
}

struct PathDefinition: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let directionID: String
    let title: String
    let promise: String
    let weeks: Int
    let version: Int
    let books: [PathBookDefinition]
}

enum PathBookRole: String, Decodable, CaseIterable, Sendable {
    case foundation
    case expand
    case counterExample
    case closing

    var displayName: String {
        switch self {
        case .foundation: "Foundation"
        case .expand: "Expand"
        case .counterExample: "Counterexample"
        case .closing: "Closing"
        }
    }
}

struct PathBookDefinition: Decodable, Equatable, Identifiable, Sendable {
    var id: String { key }

    let key: String
    let catalogID: String?
    let title: String
    let author: String
    let role: PathBookRole
    let whyNow: String
    let preQuestions: [String]
    let keyChapters: [String]
    let postCheck: [String]
    let bridgeFromPrev: String?
    let bridgeToNext: String?
}

struct PathCatalogValidationError: Error, Equatable {
    enum Kind: Equatable {
        case emptyDirections
        case duplicateDirectionID(String)
        case duplicatePathID(String)
        case directionMismatch(pathID: String, directionID: String)
        case pathWeekMismatch(pathID: String, weeks: Int, bookCount: Int)
        case duplicateBookKey(pathID: String, key: String)
        case emptyBookField(pathID: String, key: String, field: String)
    }

    let kind: Kind
}