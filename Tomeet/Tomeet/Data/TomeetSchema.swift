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