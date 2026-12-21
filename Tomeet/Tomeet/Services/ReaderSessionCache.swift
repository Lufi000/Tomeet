import Foundation

/// 最近在读的解析/分页结果缓存。
///
/// 同一本书 + 同一套排版参数再次打开时直接命中：不再重新解析 EPUB、重新分页，
/// 开书时就不会再出现空白纸页反复翻动等 loading 的阶段。
/// 只保留内存里最近几本（LRU），换字号/边距/旋转后 key 变化自然重新分页。
/// 同 key 的加载会合并成一次后台任务：首页预热与用户点开同时发生时不会重复解析。
@MainActor
final class ReaderSessionCache {
    struct Entry: Sendable {
        let document: BookDocument
        let pages: [PaginatedChapter]
    }

    static let shared = ReaderSessionCache()
    /// 最多保留最近使用的几本。
    static let capacity = 3

    private struct Key: Hashable {
        let bookID: UUID
        let sourceName: String
        let pageWidth: CGFloat
        let pageHeight: CGFloat
        let insetTop: CGFloat
        let insetLeading: CGFloat
        let insetBottom: CGFloat
        let insetTrailing: CGFloat
        let fontSize: CGFloat
        let lineSpacing: CGFloat
        let paragraphSpacing: CGFloat
        let firstLineIndent: CGFloat
        let lineHeightMultiple: CGFloat
        let horizontalInset: CGFloat
        let verticalInset: CGFloat

        /// 刻意不包含主题：主题只重上墨色（渲染端按角色重上色），不参与分页，换主题也能命中。
        init(book: Book, context: PaginationContext) {
            bookID = book.id
            sourceName = book.sourceFileName ?? ""
            pageWidth = context.pageSize.width
            pageHeight = context.pageSize.height
            insetTop = context.safeAreaInsets.top
            insetLeading = context.safeAreaInsets.leading
            insetBottom = context.safeAreaInsets.bottom
            insetTrailing = context.safeAreaInsets.trailing
            fontSize = context.fontSize
            lineSpacing = context.lineSpacing
            paragraphSpacing = context.paragraphSpacing
            firstLineIndent = context.firstLineIndent
            lineHeightMultiple = context.lineHeightMultiple
            horizontalInset = context.horizontalInset
            verticalInset = context.verticalInset
        }
    }

    private var entries: [Key: Entry] = [:]
    private var recency: [Key] = []
    private var inFlight: [Key: Task<Entry, Error>] = [:]

    func contains(book: Book, context: PaginationContext) -> Bool {
        entries[Key(book: book, context: context)] != nil
    }

    func entry(for book: Book, context: PaginationContext) -> Entry? {
        let key = Key(book: book, context: context)
        guard let entry = entries[key] else { return nil }
        touch(key)
        return entry
    }

    /// 取缓存；没有就合并同 key 的加载，或启动一次后台解析/分页并写入缓存。
    func loadEntry(
        book: Book,
        context: PaginationContext,
        loader: @escaping @Sendable () async throws -> Entry
    ) async throws -> Entry {
        let key = Key(book: book, context: context)
        if let cached = entries[key] {
            touch(key)
            return cached
        }
        let task: Task<Entry, Error>
        if let existing = inFlight[key] {
            task = existing
        } else {
            task = Task.detached(priority: .userInitiated) {
                try await loader()
            }
            inFlight[key] = task
        }
        do {
            let loaded = try await task.value
            inFlight.removeValue(forKey: key)
            if let cached = entries[key] {
                touch(key)
                return cached
            }
            entries[key] = loaded
            touch(key)
            evictIfNeeded()
            return loaded
        } catch {
            inFlight.removeValue(forKey: key)
            throw error
        }
    }

    func removeAll() {
        entries.removeAll()
        recency.removeAll()
    }

    private func touch(_ key: Key) {
        recency.removeAll { $0 == key }
        recency.append(key)
    }

    private func evictIfNeeded() {
        while recency.count > Self.capacity {
            let evicted = recency.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}
