import Foundation
import SwiftData

/// 已发布的结构，**不要改**。新增模型一律进 V2。
///
/// 必须引用独立的快照类型，不能直接引用活的 `Book.self`：已发布库的模型哈希是冻结的，
/// 一旦给活类型加字段（例如 `pageCount`），V1 哈希就对不上真机旧库，staged migration 会报
/// "Cannot use staged migration with an unknown model version"，App 启动即闪退。
enum TomeetSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Book.self, ReaderSettings.self, DailyReading.self, Bookmark.self, Highlight.self]
    }

    /// V1 的 `Book` 快照（与已发布库逐字段一致，不含 `pageCount`）。
    @Model
    final class Book {
        @Attribute(.unique) var id: UUID
        var title: String
        var author: String
        var coverImageName: String?
        var format: BookFormat
        var addedDate: Date
        var lastOpenedDate: Date?
        var readingProgress: Double
        var isNew: Bool
        var isDownloaded: Bool
        var collection: String?
        var sourceFileName: String?
        var currentLocation: String?
        var themes: [String] = []
        var catalogID: String?
        var summary: String?
        var audioFileName: String?
        var listenPosition: Double?
        var audioAlignmentFileName: String?

        init(
            id: UUID = UUID(),
            title: String,
            author: String,
            coverImageName: String? = nil,
            format: BookFormat,
            addedDate: Date = .now,
            lastOpenedDate: Date? = nil,
            readingProgress: Double = 0,
            isNew: Bool = true,
            isDownloaded: Bool = true,
            collection: String? = nil,
            sourceFileName: String? = nil,
            currentLocation: String? = nil,
            themes: [String] = [],
            catalogID: String? = nil,
            summary: String? = nil,
            audioFileName: String? = nil,
            listenPosition: Double? = nil,
            audioAlignmentFileName: String? = nil
        ) {
            self.id = id
            self.title = title
            self.author = author
            self.coverImageName = coverImageName
            self.format = format
            self.addedDate = addedDate
            self.lastOpenedDate = lastOpenedDate
            self.readingProgress = readingProgress
            self.isNew = isNew
            self.isDownloaded = isDownloaded
            self.collection = collection
            self.sourceFileName = sourceFileName
            self.currentLocation = currentLocation
            self.themes = themes
            self.catalogID = catalogID
            self.summary = summary
            self.audioFileName = audioFileName
            self.listenPosition = listenPosition
            self.audioAlignmentFileName = audioAlignmentFileName
        }
    }
}

/// V2 只做加法：五个新模型，旧模型一个字段都没动。
enum TomeetSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            Book.self,
            ReaderSettings.self,
            DailyReading.self,
            Bookmark.self,
            Highlight.self,
            ReadingRecord.self,
            Reflection.self,
            UserLLMProvider.self,
            DiscoveryPreferenceRecord.self,
            AchievementUnlock.self,
        ]
    }
}

enum TomeetMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [TomeetSchemaV1.self, TomeetSchemaV2.self]
    }

    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: TomeetSchemaV1.self, toVersion: TomeetSchemaV2.self)]
    }
}