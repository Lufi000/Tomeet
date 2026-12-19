import Foundation
import SwiftData
import Testing
@testable import Tomeet

/// V1 真实落盘 → V3 打开。只有真开一次库，才知道 lightweight 迁移是不是真的 lightweight。
@Suite("Schema migration")
struct MigrationTests {
    @Test func v1StoreOpensUnderV3AndKeepsData() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tomeet-migration-\(UUID().uuidString).store")

        let bookID = UUID()
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))

        // 1. 按 V1 建库并写入旧数据。
        var v1Container: ModelContainer? = try ModelContainerFactory.makeV1(at: url)
        do {
            let context = ModelContext(try #require(v1Container))
            let book = Book(
                id: bookID,
                title: "Migration Book",
                author: "Old Author",
                format: .epub,
                readingProgress: 0.42,
                sourceFileName: "migration-book",
                currentLocation: "3:120",
                themes: ["know-yourself"],
                catalogID: "migration-book"
            )
            context.insert(book)
            context.insert(DailyReading(date: day, readSeconds: 600, listenSeconds: 120))
            context.insert(Highlight(
                bookID: bookID,
                chapterIndex: 1,
                charOffset: 10,
                length: 5,
                text: "hello"
            ))
            try context.save()
        }
        v1Container = nil

        // 2. 用 V3 + 迁移计划打开同一个文件。
        let v2Container = try ModelContainerFactory.make(at: url)
        let context = ModelContext(v2Container)

        let books = try context.fetch(FetchDescriptor<Book>())
        #expect(books.count == 1)
        let book = try #require(books.first)
        #expect(book.id == bookID)
        #expect(book.title == "Migration Book")
        #expect(book.readingProgress == 0.42)
        #expect(book.currentLocation == "3:120")
        #expect(book.themes == ["know-yourself"])

        let daily = try context.fetch(FetchDescriptor<DailyReading>())
        #expect(daily.count == 1)
        #expect(daily.first?.readSeconds == 600)

        let highlights = try context.fetch(FetchDescriptor<Highlight>())
        #expect(highlights.count == 1)

        // 3. 新模型可用，并且旧数据还在。
        context.insert(ReadingRecord(date: day, seconds: 300, bookID: bookID, bookTitle: "Migration Book"))
        context.insert(Reflection(date: day, bookID: bookID, bookTitle: "Migration Book", rating: 4, note: "good"))
        try context.save()

        let records = try context.fetch(FetchDescriptor<ReadingRecord>())
        #expect(records.count == 1)
        #expect(records.first?.seconds == 300)
        let reflections = try context.fetch(FetchDescriptor<Reflection>())
        #expect(reflections.first?.rating == 4)

        let oldBook = try #require(try context.fetch(FetchDescriptor<Book>()).first)
        let reflection = Reflection(
            date: .now,
            bookID: oldBook.id,
            bookTitle: oldBook.title,
            rating: nil,
            note: "老数据",
            source: .wechat,
            pathBookKey: "finance-01-kid"
        )
        context.insert(reflection)
        try context.save()

        let reflectionID = reflection.id
        let freshContext = ModelContext(v2Container)
        let reloaded = try #require(
            try freshContext.fetch(FetchDescriptor<Reflection>()).first { $0.id == reflectionID }
        )
        #expect(reloaded.source == .wechat)
        #expect(reloaded.pathBookKey == "finance-01-kid")
        #expect(try context.fetch(FetchDescriptor<PathEnrollment>()).isEmpty)
    }

    /// 134504 的回归测试：V2 已落盘的 store 里带 Reflection 行，V3 必须能识别并迁移。
    @Test func v2ReflectionRowsSurviveUpgradeToV3() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tomeet-v2-migration-\(UUID().uuidString).store")

        let bookID = UUID()
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        let reflectionID = UUID()

        // 1. 按 V2 结构建库，写入 V2 时期的 Reflection。
        var v2Container: ModelContainer? = try ModelContainerFactory.makeV2(at: url)
        do {
            let context = ModelContext(try #require(v2Container))
            context.insert(Book(
                id: bookID,
                title: "V2 Book",
                author: "Old Author",
                format: .epub,
                readingProgress: 0.1,
                sourceFileName: "v2-book",
                currentLocation: "1:0",
                themes: [],
                catalogID: "v2-book"
            ))
            context.insert(TomeetSchemaV2.Reflection(
                date: day,
                bookID: bookID,
                bookTitle: "V2 Book",
                rating: 5,
                note: "V2 时期写的",
                id: reflectionID
            ))
            try context.save()
        }
        v2Container = nil

        // 2. 用 V3 + 迁移计划打开同一个文件。
        let container = try ModelContainerFactory.make(at: url)
        let context = ModelContext(container)

        let reflections = try context.fetch(FetchDescriptor<Reflection>())
        #expect(reflections.count == 1)
        let reflection = try #require(reflections.first)
        #expect(reflection.id == reflectionID)
        #expect(reflection.note == "V2 时期写的")
        #expect(reflection.bookTitle == "V2 Book")
        #expect(reflection.source == .reflection)
        #expect(reflection.pathBookKey == nil)
        #expect(try context.fetch(FetchDescriptor<Book>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<PathEnrollment>()).isEmpty)
    }

    @Test func v3ModelsAreAllRegistered() {
        #expect(TomeetSchemaV3.models.count == TomeetSchemaV2.models.count + 1)
        #expect(TomeetMigrationPlan.schemas.count == 3)
        #expect(TomeetMigrationPlan.stages.count == 2)
        #expect(TomeetSchemaV3.models.contains { $0 == Reflection.self })
        #expect(TomeetSchemaV3.models.contains { $0 == PathEnrollment.self })
    }
}