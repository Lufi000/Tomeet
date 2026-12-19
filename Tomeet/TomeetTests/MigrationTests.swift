import Foundation
import SQLite3
import SwiftData
import Testing
@testable import Tomeet

/// V1 真实落盘 → V2 打开。只有真开一次库，才知道 lightweight 迁移是不是真的 lightweight。
@Suite("Schema migration")
struct MigrationTests {
    @Test func v1StoreOpensUnderV2AndKeepsData() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tomeet-migration-\(UUID().uuidString).store")

        let bookID = UUID()
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))

        // 1. 按 V1 建库并写入旧数据。
        var v1Container: ModelContainer? = try ModelContainerFactory.makeV1(at: url)
        do {
            let context = ModelContext(try #require(v1Container))
            let book = TomeetSchemaV1.Book(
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

        // 2. 用 V2 + 迁移计划打开同一个文件。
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
    }

    /// 真机已发布库的 V1 模型哈希（从实际旧库 Z_METADATA 拷出）。
    /// V1 只要有一点字段变化，哈希就对不上旧库，staged migration 报 unknown model version → 启动闪退。
    @Test func v1ModelHashesMatchPublishedStore() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tomeet-v1-hashes-\(UUID().uuidString).store")
        let container = try ModelContainerFactory.makeV1(at: url)
        withExtendedLifetime(container) {}

        var db: OpaquePointer?
        #expect(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        #expect(sqlite3_prepare_v2(db, "SELECT Z_PLIST FROM Z_METADATA", -1, &statement, nil) == SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        #expect(sqlite3_step(statement) == SQLITE_ROW)
        let count = Int(sqlite3_column_bytes(statement, 0))
        let data = Data(bytes: sqlite3_column_blob(statement, 0)!, count: count)
        let start = try #require(data.range(of: Data("bplist".utf8)))
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data[start.lowerBound...], format: nil) as? [String: Any]
        )
        let hashes = try #require(plist["NSStoreModelVersionHashes"] as? [String: Data])

        let published: [String: String] = [
            "Book": "a97f1fd3577a28ebfd67fea3e914b00999a4ec1ba24a4f18228adcd7c06d3edb",
            "Bookmark": "5a9167da5ca1eb23c863fb29284f79274a2ce40d8a86e63d6b3c8b703de1211c",
            "DailyReading": "13a0aa54cb49a2f494c37447c580886095eadc3616c853ed5f3c6aa2aecb6b89",
            "Highlight": "1b13826e0b52f7f924aaa90fed675b41f2ce2cd75267702b952d064d54b47163",
            "ReaderSettings": "b135582b8f3115f9bef920e9b41836f710a34f27709f9d56d720bd1542873f06",
        ]
        #expect(hashes.count == published.count)
        for (name, expected) in published {
            let actual = hashes[name]?.map { String(format: "%02x", $0) }.joined()
            #expect(actual == expected, "V1 \(name) 的模型哈希和已发布库不一致")
        }
    }

    @Test func v2ModelsAreAllRegistered() {
        let names = Set(TomeetSchemaV2.models.map { String(describing: $0) })
        #expect(names.contains("ReadingRecord"))
        #expect(names.contains("Reflection"))
        #expect(names.contains("UserLLMProvider"))
        #expect(names.contains("DiscoveryPreferenceRecord"))
        #expect(names.contains("AchievementUnlock"))
        #expect(TomeetMigrationPlan.stages.count == 1)
    }
}