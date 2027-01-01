import Foundation
import SwiftData

@MainActor
final class ProviderRepository: ProviderConfiguring {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func providers() throws -> [LLMProviderConfig] {
        try context.fetch(FetchDescriptor<UserLLMProvider>(
            sortBy: [SortDescriptor(\.createdAt)]
        ))
        .compactMap { row in
            guard let kind = LLMProviderKind(rawValue: row.kindRaw) else { return nil }
            return LLMProviderConfig(
                id: row.id,
                name: row.name,
                kind: kind,
                baseURL: row.baseURL,
                model: row.model,
                keychainAccount: row.keychainAccount
            )
        }
    }

    func saveProvider(_ config: LLMProviderConfig) throws {
        let targetID = config.id
        let descriptor = FetchDescriptor<UserLLMProvider>(
            predicate: #Predicate { $0.id == targetID }
        )
        if let row = try context.fetch(descriptor).first {
            row.name = config.name
            row.kindRaw = config.kind.rawValue
            row.baseURL = config.baseURL
            row.model = config.model
        } else {
            context.insert(UserLLMProvider(
                id: config.id,
                name: config.name,
                kindRaw: config.kind.rawValue,
                baseURL: config.baseURL,
                model: config.model,
                keychainAccount: config.keychainAccount
            ))
        }
        try context.save()
    }

    func deleteProvider(id: UUID) throws {
        let descriptor = FetchDescriptor<UserLLMProvider>(
            predicate: #Predicate { $0.id == id }
        )
        for row in try context.fetch(descriptor) {
            context.delete(row)
        }
        try context.save()
    }
}