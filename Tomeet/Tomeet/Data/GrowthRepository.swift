import Foundation
import SwiftData

@MainActor
final class GrowthRepository {
    private let context: ModelContext
    private let reading: ReadingRepository

    init(context: ModelContext) {
        self.context = context
        self.reading = ReadingRepository(context: context)
    }

    /// 计算档案，并把“第一次解锁”的动物记下来。重复调用不会重复插行。
    func evaluate(now: Date = .now) throws -> GrowthProfile {
        let stats = try reading.statistics(now: now)
        let profile = GrowthProfile.make(statistics: stats)
        for animal in Animal.unlocked(totalMinutes: profile.totalMinutes) where animal.requiredMinutes > 0 {
            let id = "animal:\(animal.rawValue)"
            let descriptor = FetchDescriptor<AchievementUnlock>(
                predicate: #Predicate { $0.achievementID == id }
            )
            if try context.fetch(descriptor).isEmpty {
                context.insert(AchievementUnlock(achievementID: id, unlockedAt: now))
            }
        }
        try context.save()
        return profile
    }

    /// 取出还没展示过解锁动效的动物，并标记为已看。
    func drainNewlyUnlockedAnimals(now: Date = .now) throws -> [Animal] {
        let descriptor = FetchDescriptor<AchievementUnlock>(
            predicate: #Predicate { $0.seenAt == nil }
        )
        let pending = try context.fetch(descriptor)
        var animals: [Animal] = []
        for unlock in pending {
            unlock.seenAt = now
            let raw = unlock.achievementID.replacingOccurrences(of: "animal:", with: "")
            if let animal = Animal(rawValue: raw) { animals.append(animal) }
        }
        if !pending.isEmpty { try context.save() }
        return animals.sorted { $0.requiredMinutes < $1.requiredMinutes }
    }
}