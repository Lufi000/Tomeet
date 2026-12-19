import Foundation

struct ReflectionDraft: Equatable, Sendable {
    var bookID: UUID
    var bookTitle: String
    var rating: Int?
    var note: String
    var date: Date
    var source: NoteSource = .reflection
    var pathBookKey: String? = nil
}

struct ReflectionEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let bookID: UUID
    let bookTitle: String
    let rating: Int?
    let note: String
}

/// View 层依赖这些协议，测试可以换成内存实现。
protocol ReadingHistoryProviding {
    func statistics(now: Date) throws -> ReadingStatistics
    func reflections(limit: Int?) throws -> [ReflectionEntry]
    func saveReflection(_ draft: ReflectionDraft) throws
}

protocol ProviderConfiguring {
    func providers() throws -> [LLMProviderConfig]
    func saveProvider(_ config: LLMProviderConfig) throws
    func deleteProvider(id: UUID) throws
}

protocol SecretStoring {
    func setSecret(_ secret: String, account: String) throws
    func secret(account: String) throws -> String?
    func deleteSecret(account: String) throws
}