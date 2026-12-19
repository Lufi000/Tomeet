import Foundation
import SwiftData

/// 一次阅读/听书会话的时长（秒）。与 `DailyReading` 并存：
/// `DailyReading` 继续喂首页目标环，这张表负责按书记账（Journal / Growth / Ruler）。
@Model
final class ReadingRecord {
    @Attribute(.unique) var id: UUID
    var date: Date
    var seconds: Int
    var bookID: UUID
    var bookTitle: String

    init(date: Date, seconds: Int, bookID: UUID, bookTitle: String, id: UUID = UUID()) {
        self.id = id
        self.date = date
        self.seconds = seconds
        self.bookID = bookID
        self.bookTitle = bookTitle
    }

    /// 与 `DailyReading.add` 一起调用。不足 1 秒不记，避免无意义的行。
    static func add(readSeconds: TimeInterval,
                    listenSeconds: TimeInterval,
                    bookID: UUID,
                    bookTitle: String,
                    on date: Date,
                    to context: ModelContext) throws {
        let seconds = Int((readSeconds + listenSeconds).rounded())
        guard seconds > 0 else { return }
        context.insert(ReadingRecord(date: date, seconds: seconds, bookID: bookID, bookTitle: bookTitle))
        try context.save()
    }
}

/// 手账里的一条读后感。`rating` 可空：可以只写字不打星。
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

/// 用户自带的模型服务。**这里没有 key** —— key 在 Keychain，`keychainAccount` 是它的名字。
@Model
final class UserLLMProvider {
    @Attribute(.unique) var id: UUID
    var name: String
    var kindRaw: String
    var baseURL: String
    var model: String
    var keychainAccount: String
    var createdAt: Date

    init(id: UUID = UUID(),
         name: String,
         kindRaw: String,
         baseURL: String,
         model: String,
         keychainAccount: String,
         createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.kindRaw = kindRaw
        self.baseURL = baseURL
        self.model = model
        self.keychainAccount = keychainAccount
        self.createdAt = createdAt
    }
}

@Model
final class DiscoveryPreferenceRecord {
    @Attribute(.unique) var id: UUID
    var themes: [String]
    var includePublicDomain: Bool
    var includeUploads: Bool
    var maxMinutes: Int?

    init(id: UUID = UUID(),
         themes: [String] = [],
         includePublicDomain: Bool = true,
         includeUploads: Bool = true,
         maxMinutes: Int? = nil) {
        self.id = id
        self.themes = themes
        self.includePublicDomain = includePublicDomain
        self.includeUploads = includeUploads
        self.maxMinutes = maxMinutes
    }
}

/// 只记动物解锁的“第一次”。`seenAt` 为空 = 还没给用户看过解锁动效。
@Model
final class AchievementUnlock {
    @Attribute(.unique) var id: UUID
    var achievementID: String
    var unlockedAt: Date
    var seenAt: Date?

    init(achievementID: String, unlockedAt: Date = .now, seenAt: Date? = nil, id: UUID = UUID()) {
        self.id = id
        self.achievementID = achievementID
        self.unlockedAt = unlockedAt
        self.seenAt = seenAt
    }
}