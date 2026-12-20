import Foundation

/// 尺子上的一个书脊。只描述「已经摆在尺子上的一本书」，不负责从 Book 映射。
struct RulerBook: Identifiable, Hashable, Sendable {
    let id: UUID
    let title: String
    let thicknessCM: Double
    let progress: Double
    let isFinished: Bool

    init(
        id: UUID = UUID(),
        title: String,
        thicknessCM: Double,
        progress: Double = 1,
        isFinished: Bool = true
    ) {
        self.id = id
        self.title = title
        self.thicknessCM = thicknessCM
        self.progress = min(max(progress, 0), 1)
        self.isFinished = isFinished
    }

    /// VoiceOver 读的一句话：书名、状态、厚度都是实际数值，不出现「大概」「飞快」这类主观词。
    var accessibilityLabel: String {
        let state = isFinished
            ? String(localized: "Finished")
            : String(localized: "\(Int((progress * 100).rounded()))% read")
        return String(localized: "\(title), \(state), spine \(ReadingMetrics.centimetersText(thicknessCM)) centimeters")
    }
}

/// 尺子的纯布局数学。1 厘米 = 40pt，让最薄的书脊（1.1cm）正好是 44pt 的点击宽度。
enum RulerLayout {
    static let pointsPerCM: CGFloat = 40
    /// HIG 的移动端最小点击尺寸，也正好是最薄书脊的宽度。
    static let minimumHitWidth: CGFloat = 44
    /// 左侧留白，避免 0 刻度标签被裁掉。
    static let leadingInset: CGFloat = Spacing.md

    static func spineWidth(_ book: RulerBook) -> CGFloat {
        max(CGFloat(book.thicknessCM) * pointsPerCM, minimumHitWidth)
    }

    /// 每个书脊左侧边缘的绝对 x 坐标（含 `leadingInset`）。
    static func offsets(_ books: [RulerBook]) -> [CGFloat] {
        var x = leadingInset
        return books.map { book in
            defer { x += spineWidth(book) }
            return x
        }
    }

    static func totalWidth(_ books: [RulerBook]) -> CGFloat {
        leadingInset + books.reduce(0) { $0 + spineWidth($1) }
    }
}