import Foundation

/// 成长系统与尺子共用的唯一高度来源。
///
/// 这一层不依赖 SwiftData：调用方把 `Book` / `ReadingRecord` / `Rating` / `Reflection`
/// 映射成 `GrowthBookInput`，之后的厘米数只由这里算。**不允许**在 View 里再乘一次。
enum ReadingMetrics {
    /// 每页纸的厚度。320 页 ≈ 2.08 厘米，和一本常见平装书相当。
    static let cmPerPage: Double = 0.0065
    /// 再薄的册子也占 1.1 厘米 —— 这恰好是尺子上 44pt 的点击宽度（40pt/cm）。
    static let minThicknessCM: Double = 1.1
    /// 再厚的书也占 4.5 厘米，避免单本教科书把尺子撑爆。
    static let maxThicknessCM: Double = 4.5
    /// 页数缺失时的默认厚度（约 277 页）。
    static let defaultThicknessCM: Double = 1.8

    /// 书脊厚度：页数 × 每页厚度，夹在上下限之间。
    static func thicknessCM(for book: GrowthBookInput) -> Double {
        guard let pages = book.pageCount, pages > 0 else { return defaultThicknessCM }
        return min(max(Double(pages) * cmPerPage, minThicknessCM), maxThicknessCM)
    }

    /// 累计阅读高度**只统计读完的书**。
    ///
    /// 这样成长页的厘米数与尺子的总长永远相等（尺子也只摆读过的书）。
    /// 在读进度不参与高度，避免「书脊随进度变窄」这种物理上说不通的表达。
    static func heightCM(for book: GrowthBookInput) -> Double {
        book.isFinished ? thicknessCM(for: book) : 0
    }

    static func totalHeightCM(_ books: [GrowthBookInput]) -> Double {
        books.reduce(0) { $0 + heightCM(for: $1) }
    }

    /// 统一的厘米文案：整数不显示小数点，其余保留一位。
    static func centimetersText(_ cm: Double) -> String {
        cm.formatted(.number.precision(.fractionLength(0...1)))
    }
}

/// 成长模块的输入值类型。
///
/// 主会话的 SwiftData 模型（`Book`、`ReadingRecord`、`Rating`、`Reflection`）不在这里出现：
/// 适配层只负责填这个结构体，Domain 因此可以脱离数据库单测。
struct GrowthBookInput: Identifiable, Hashable, Sendable {
    let id: UUID
    let title: String
    let pageCount: Int?
    let progress: Double
    let finishedDate: Date?
    /// 1...5；没评分是 `nil`。
    let rating: Int?
    let hasReflection: Bool
    /// 评分或读后感发生的最近时间，用于给解锁时间排序。
    let engagementDate: Date?
    let addedDate: Date

    init(
        id: UUID = UUID(),
        title: String,
        pageCount: Int? = nil,
        progress: Double = 0,
        finishedDate: Date? = nil,
        rating: Int? = nil,
        hasReflection: Bool = false,
        engagementDate: Date? = nil,
        addedDate: Date = .now
    ) {
        self.id = id
        self.title = title
        self.pageCount = pageCount
        self.progress = progress
        self.finishedDate = finishedDate
        self.rating = rating
        self.hasReflection = hasReflection
        self.engagementDate = engagementDate
        self.addedDate = addedDate
    }

    /// 进度到 100% 也算读完 —— `finishedDate` 可能是老数据里缺的。
    var isFinished: Bool {
        finishedDate != nil || progress >= 1
    }
}