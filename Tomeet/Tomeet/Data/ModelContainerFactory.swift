import Foundation
import SwiftData

enum ModelContainerFactory {
    /// App 与测试都在用的入口，签名保持不变。
    static func make(isStoredInMemoryOnly: Bool) throws -> ModelContainer {
        try make(url: nil, isStoredInMemoryOnly: isStoredInMemoryOnly)
    }

    /// 迁移测试用：在指定文件上打开 V2（会跑 V1→V2 迁移）。
    static func make(at url: URL) throws -> ModelContainer {
        try make(url: url, isStoredInMemoryOnly: false)
    }

    /// 仅迁移测试用：按 V1 结构在指定文件上建库。
    static func makeV1(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TomeetSchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, url: url)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private static func make(url: URL?, isStoredInMemoryOnly: Bool) throws -> ModelContainer {
        let schema = Schema(versionedSchema: TomeetSchemaV2.self)
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration(schema: schema, url: url)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: isStoredInMemoryOnly)
        }
        // 不用 staged migration plan：真机 iOS 27 上 V1→V2 staged migration 会在启动时卡死
        // （进程挂起 5 分钟以上，白屏）。V2 只做加法，交给 Core Data 自动轻量迁移即可。
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}