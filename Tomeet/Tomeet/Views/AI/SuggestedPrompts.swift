import Foundation

/// 对话页首次进入的预设问题:优先用书在 catalog 里的 discussionQuestions,
/// 否则给三条通用问题。
enum SuggestedPrompts {
    static func prompts(for book: Book) -> [String] {
        if let catalogID = book.catalogID,
           let catalog = try? InitialLibraryLoader.load(),
           let initial = InitialLibraryLoader.book(for: catalogID, in: catalog),
           let questions = initial.discussionQuestions, !questions.isEmpty {
            return Array(questions.prefix(3))
        }
        return [
            String(localized: "What is this book about?"),
            String(localized: "Tell me about the author"),
            String(localized: "What can I take from this book?")
        ]
    }
}
