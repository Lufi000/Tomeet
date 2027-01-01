import Foundation

/// 小组件 → App 的笔记深链：`tomeet://note?kind=highlight&id=<uuid>`。
/// 放在 WidgetCore 里，Widget 负责生成，App 负责解析。
enum WidgetNoteDeepLink {
    static let scheme = "tomeet"
    static let host = "note"

    struct Target: Equatable, Sendable {
        let kind: WidgetNoteKind
        let id: UUID
    }

    static func url(for note: WidgetNote) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = [
            URLQueryItem(name: "kind", value: note.kind.rawValue),
            URLQueryItem(name: "id", value: note.id.uuidString),
        ]
        return components.url!
    }

    static func target(from url: URL) -> Target? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == scheme,
              components.host?.lowercased() == host,
              let items = components.queryItems,
              let kindRaw = items.first(where: { $0.name == "kind" })?.value,
              let kind = WidgetNoteKind(rawValue: kindRaw),
              let idRaw = items.first(where: { $0.name == "id" })?.value,
              let id = UUID(uuidString: idRaw)
        else { return nil }
        return Target(kind: kind, id: id)
    }
}
