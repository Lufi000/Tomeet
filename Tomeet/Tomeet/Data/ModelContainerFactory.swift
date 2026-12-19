import Foundation
import SwiftData

enum ModelContainerFactory {
    /// App 与测试都在用的入口，签名保持不变。
    static func make(isStoredInMemoryOnly: Bool) throws -> ModelContainer {
        try make(url: nil, isStoredInMemoryOnly: isStoredInMemoryOnly)
    }

    /// 迁移测试用：在指定文件上打开 V3（会跑 V1→V2→V3 迁移）。
    static func make(at url: URL) throws -> ModelContainer {
        try make(url: url, isStoredInMemoryOnly: false)
    }

    /// 仅迁移测试用：按 V1 结构在指定文件上建库。
    static func makeV1(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TomeetSchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: url)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// 仅迁移测试用：按 V2 结构在指定文件上建库（含 V2 的 Reflection 快照）。
    static func makeV2(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TomeetSchemaV2.self)
        let configuration = ModelConfiguration(schema: schema, url: url)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private static func make(url: URL?, isStoredInMemoryOnly: Bool) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TomeetSchemaV3.self)
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: isStoredInMemoryOnly)
        }
        return try ModelContainer(
            for: schema,
            migrationPlan: TomeetMigrationPlan.self,
            configurations: [configuration]
        )
    }
}