import SwiftData
import SwiftUI

/// 设置里的 AI 入口：先选一本书，再进入对话。
struct AIBookPickerView: View {
    @Query private var books: [Book]

    var body: some View {
        List(books) { book in
            NavigationLink {
                BookChatView(book: book)
                    .navigationTitle(book.title)
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack(spacing: Spacing.sm) {
                    BookCoverView(book: book)
                        .frame(width: Spacing.xl)
                    VStack(alignment: .leading, spacing: Spacing.halfStep) {
                        Text(book.title)
                            .tText(.cellTitle)
                            .lineLimit(2)
                        Text(book.author)
                            .tText(.meta)
                            .lineLimit(1)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Ask AI")
        .overlay {
            if books.isEmpty {
                ContentUnavailableView(
                    "No Books Yet",
                    systemImage: "books.vertical",
                    description: Text("Import a book to ask questions about it.")
                )
            }
        }
    }
}
