import Foundation
import SwiftData
import Testing
@testable import Tomeet

enum PathFixture {
    static func path(version: Int = 1, bookCount: Int = 4) -> PathDefinition {
        PathDefinition(
            id: "finance-basics",
            directionID: "finance",
            title: "Finance Basics",
            promise: "Four weeks",
            weeks: bookCount,
            version: version,
            books: (1...bookCount).map { index in
                PathBookDefinition(
                    key: "book-\(index)",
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
    }
}

@Suite("Path repository")
@MainActor
struct PathRepositoryTests {
    // ModelContext 不持有其 ModelContainer；局部 container 释放后 insert 会崩溃，这里保持强引用。
    private static var retainedContainers: [ModelContainer] = []

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.make(isStoredInMemoryOnly: true)
        Self.retainedContainers.append(container)
        return container.mainContext
    }

    @Test func joiningCreatesOneEnrollmentPinnedToThePathVersion() throws {
        let context = try makeContext()
        let repo = PathRepository(context: context)
        let joinedAt = Date(timeIntervalSince1970: 1_700_000_000)

        let enrollment = try repo.enroll(path: PathFixture.path(), now: joinedAt)

        #expect(enrollment.pathID == "finance-basics")
        #expect(enrollment.pathVersion == 1)
        #expect(enrollment.directionID == "finance")
        #expect(enrollment.joinedAt == joinedAt)
        #expect(try context.fetch(FetchDescriptor<PathEnrollment>()).count == 1)
    }

    @Test func rejoiningSamePathKeepsProgress() throws {
        let context = try makeContext()
        let repo = PathRepository(context: context)

        let first = try repo.enroll(path: PathFixture.path())
        try repo.markBookCompleted("book-1", in: first)
        let second = try repo.enroll(path: PathFixture.path(version: 2))

        #expect(second.persistentModelID == first.persistentModelID)
        #expect(second.pathVersion == 1)
        #expect(second.completedBookKeys == ["book-1"])
        #expect(try context.fetch(FetchDescriptor<PathEnrollment>()).count == 1)
    }

    @Test func markBookCompletedIsIdempotent() throws {
        let context = try makeContext()
        let repo = PathRepository(context: context)
        let enrollment = try repo.enroll(path: PathFixture.path())

        try repo.markBookCompleted("book-2", in: enrollment)
        try repo.markBookCompleted("book-2", in: enrollment)

        #expect(enrollment.completedBookKeys == ["book-2"])
    }

    @Test func activeEnrollmentIsTheMostRecentJoin() throws {
        let context = try makeContext()
        let repo = PathRepository(context: context)
        let older = try repo.enroll(path: PathFixture.path(), now: Date(timeIntervalSince1970: 1_000))
        let newer = try repo.enroll(
            path: PathDefinition(
                id: "psychology-basics",
                directionID: "psychology",
                title: "Psychology Basics",
                promise: "Four weeks",
                weeks: 1,
                version: 1,
                books: Array(PathFixture.path(bookCount: 1).books)
            ),
            now: Date(timeIntervalSince1970: 2_000)
        )

        #expect(try repo.activeEnrollment()?.persistentModelID == newer.persistentModelID)
        #expect(try repo.enrollment(pathID: "psychology-basics")?.persistentModelID == newer.persistentModelID)
        #expect(older.pathID == "finance-basics")
    }
}