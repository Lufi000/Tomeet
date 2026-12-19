import Foundation
import SwiftData

/// 已发布的结构，**不要改**。新增模型一律进 V2。
enum TomeetSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [Book.self, ReaderSettings.self, DailyReading.self, Bookmark.self, Highlight.self]
    }
}

/// V2 只做加法：五个新模型，旧模型一个字段都没动。
enum TomeetSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    static var models: [any PersistentModel.Type] {
        TomeetSchemaV1.models + [
            ReadingRecord.self,
            TomeetSchemaV2.Reflection.self,
            UserLLMProvider.self,
            DiscoveryPreferenceRecord.self,
            AchievementUnlock.self,
        ]
    }

    /// V2 发布时的 `Reflection` 快照。SwiftData 按模型哈希识别已有 store 的版本，
    /// 如果这里继续指向已经加了 `sourceRaw`/`pathBookKey` 的 `Reflection`，
    /// 旧 V2 store 会被判成「未知版本」，staged migration 直接失败。
    /// 字段必须与 V2 发布时逐字一致 —— 不要在这里加字段。
    @Model
    final class Reflection {
        @Attribute(.unique) var id: UUID
        var date: Date
        var bookID: UUID
        var bookTitle: String
        var rating: Int?
        var note: String

        init(date: Date, bookID: UUID, bookTitle: String, rating: Int?, note: String, id: UUID = UUID()) {
            self.id = id
            self.date = date
            self.bookID = bookID
            self.bookTitle = bookTitle
            self.rating = rating
            self.note = note
        }
    }
}

/// V3：路径会员 + 笔记来源。旧模型只做加法，lightweight 迁移。
enum TomeetSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    static var models: [any PersistentModel.Type] {
        TomeetSchemaV1.models + [
            ReadingRecord.self,
            Reflection.self,
            UserLLMProvider.self,
            DiscoveryPreferenceRecord.self,
            AchievementUnlock.self,
            PathEnrollment.self,
        ]
    }
}

enum TomeetMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [TomeetSchemaV1.self, TomeetSchemaV2.self, TomeetSchemaV3.self]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: TomeetSchemaV1.self, toVersion: TomeetSchemaV2.self),
            .lightweight(fromVersion: TomeetSchemaV2.self, toVersion: TomeetSchemaV3.self),
        ]
    }
}