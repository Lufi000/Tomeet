import Foundation

enum TomeetWidgetKind {
    static let randomNote = "TomeetRandomNoteWidget"
}

enum WidgetNoteKind: String, Codable, Sendable {
    case highlight
    case reflection
}

enum WidgetNoteColor: String, Codable, CaseIterable, Sendable {
    case yellow
    case green
    case blue
    case pink
}

/// 小组件镜像里的一条笔记：展示所需字段 + 点击后跳回书内位置的最小定位信息。
/// 新增字段均为可选，旧镜像 JSON 缺键时仍能解码。
struct WidgetNote: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    let bookTitle: String
    let kind: WidgetNoteKind
    let color: WidgetNoteColor?
    let date: Date
    /// 所属书籍 ID（跳回阅读器用）。
    let bookID: UUID?
    /// 高亮锚点（与 `ReaderLocation` 同坐标系）；读后感为 nil。
    let chapterIndex: Int?
    let charOffset: Int?

    init(
        id: UUID,
        text: String,
        bookTitle: String,
        kind: WidgetNoteKind,
        color: WidgetNoteColor? = nil,
        date: Date,
        bookID: UUID? = nil,
        chapterIndex: Int? = nil,
        charOffset: Int? = nil
    ) {
        self.id = id
        self.text = text
        self.bookTitle = bookTitle
        self.kind = kind
        self.color = color
        self.date = date
        self.bookID = bookID
        self.chapterIndex = chapterIndex
        self.charOffset = charOffset
    }
}
