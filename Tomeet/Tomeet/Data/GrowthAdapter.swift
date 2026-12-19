import Foundation

/// SwiftData 模型 → 成长 Domain 的适配层。
///
/// Domain（`GrowthEngine` / `ReadingMetrics`）不依赖数据库，只吃
/// `GrowthBookInput`；这里负责把 `Book` 与每个书最新的 `Reflection` 拼进去。
enum GrowthAdapter {
    static func inputs(books: [Book], reflections: [Reflection]) -> [GrowthBookInput] {
        let latestReflection = Dictionary(grouping: reflections, by: \.bookID)
            .compactMapValues { entries in
                entries.max { $0.date < $1.date }
            }

        return books.map { book in
            let reflection = latestReflection[book.id]
            return GrowthBookInput(
                id: book.id,
                title: book.title,
                pageCount: book.pageCount,
                progress: book.readingProgress,
                // 进度到 100% 但老数据没有单独的完成日期时，用最后打开/加入时间兜底。
                finishedDate: book.readingProgress >= 1
                    ? (book.lastOpenedDate ?? book.addedDate)
                    : nil,
                rating: reflection?.rating,
                hasReflection: reflection != nil,
                engagementDate: reflection?.date,
                addedDate: book.addedDate
            )
        }
    }

    /// 尺子只摆读完的书，按完成时间从旧到新（左 → 右）。
    static func rulerBooks(from inputs: [GrowthBookInput]) -> [RulerBook] {
        inputs
            .filter(\.isFinished)
            .sorted { ($0.finishedDate ?? $0.addedDate) < ($1.finishedDate ?? $1.addedDate) }
            .map { input in
                RulerBook(
                    id: input.id,
                    title: input.title,
                    thicknessCM: ReadingMetrics.thicknessCM(for: input),
                    progress: input.progress,
                    isFinished: true
                )
            }
    }

    /// 只有下一个目标本身是“厘米”时才画目标线；读后感/评分目标不画。
    static func nextHeightGoalCM(for inputs: [GrowthBookInput]) -> Double? {
        guard let rule = GrowthEngine.snapshot(for: inputs).nextGoal?.animal.rule,
              case .height(let cm) = rule else { return nil }
        return cm
    }
}