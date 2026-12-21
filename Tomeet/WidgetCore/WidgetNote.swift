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

/// 小组件镜像里的一条笔记：只保留展示所需的字段，不含正文原文、书 ID、位置等信息。
struct WidgetNote: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    let bookTitle: String
    let kind: WidgetNoteKind
    let color: WidgetNoteColor?
    let date: Date

    init(
        id: UUID,
        text: String,
        bookTitle: String,
        kind: WidgetNoteKind,
        color: WidgetNoteColor? = nil,
        date: Date
    ) {
        self.id = id
        self.text = text
        self.bookTitle = bookTitle
        self.kind = kind
        self.color = color
        self.date = date
    }
}
