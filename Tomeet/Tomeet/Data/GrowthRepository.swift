import Foundation
import SwiftData

@MainActor
final class GrowthRepository {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    /// 从库里取书与读后感，算出成长快照，并把“第一次解锁”的动物记下来。
    /// 快照本身是纯函数；这里只负责持久化一次性庆祝动画需要的“已见过”状态。
    func evaluate(now: Date = .now) throws -> GrowthSnapshot {
        let books = try context.fetch(FetchDescriptor<Book>())
        let reflections = try context.fetch(FetchDescriptor<Reflection>())
        let inputs = GrowthAdapter.inputs(books: books, reflections: reflections)
        let snapshot = GrowthEngine.snapshot(for: inputs)

        for unlocked in snapshot.unlocked {
            let id = "animal:\(unlocked.animal.id)"
            let descriptor = FetchDescriptor<AchievementUnlock>(
                predicate: #Predicate { $0.achievementID == id }
            )
            if try context.fetch(descriptor).isEmpty {
                context.insert(AchievementUnlock(
                    achievementID: id,
                    unlockedAt: unlocked.unlockedDate
                ))
            }
        }
        try context.save()
        return snapshot
    }

    /// 取出还没展示过解锁动效的动物，并标记为已看。重复调用不会重复返回。
    func drainNewlyUnlockedAnimals(now: Date = .now) throws -> [Animal] {
        let descriptor = FetchDescriptor<AchievementUnlock>(
            predicate: #Predicate { $0.seenAt == nil }
        )
        let pending = try context.fetch(descriptor)
        var ids: Set<String> = []
        for unlock in pending {
            unlock.seenAt = now
            ids.insert(unlock.achievementID.replacingOccurrences(of: "animal:", with: ""))
        }
        if !pending.isEmpty { try context.save() }
        // 按动物目录顺序返回，别让 SwiftData 的 fetch 顺序决定庆祝顺序。
        return AnimalCatalog.all.filter { ids.contains($0.id) }
    }
}