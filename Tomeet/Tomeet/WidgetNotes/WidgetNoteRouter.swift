import Foundation
import SwiftData

/// 把小组件笔记深链解析成 App 内落点。
@MainActor
enum WidgetNoteRouter {
    enum Destination: Equatable {
        /// 打开书籍；location 非 nil 时同时把阅读位置定位到该高亮处。
        case openBook(bookID: UUID, location: ReaderLocation?)
        /// 笔记已删除或原书不在书库：退回 Note 页。
        case noteTab
        /// 不是笔记深链。
        case none
    }

    static func destination(for url: URL, in context: ModelContext) -> Destination {
        guard let target = WidgetNoteDeepLink.target(from: url) else { return .none }
        switch target.kind {
        case .highlight:
            let id = target.id
            let descriptor = FetchDescriptor<Highlight>(predicate: #Predicate { $0.id == id })
            guard let highlight = try? context.fetch(descriptor).first,
                  bookExists(id: highlight.bookID, in: context)
            else { return .noteTab }
            return .openBook(bookID: highlight.bookID, location: highlight.location)
        case .reflection:
            let id = target.id
            let descriptor = FetchDescriptor<Reflection>(predicate: #Predicate { $0.id == id })
            guard let reflection = try? context.fetch(descriptor).first,
                  bookExists(id: reflection.bookID, in: context)
            else { return .noteTab }
            return .openBook(bookID: reflection.bookID, location: nil)
        }
    }

    private static func bookExists(id: UUID, in context: ModelContext) -> Bool {
        let descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })
        return (try? context.fetch(descriptor))?.isEmpty == false
    }
}
