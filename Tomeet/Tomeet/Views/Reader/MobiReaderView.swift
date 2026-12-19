import SwiftUI
import SwiftData

/// MOBI 阅读器占位视图：导入后即可出现在书架，但完整渲染后续接入。
struct MobiReaderView: View {
    let book: Book

    @Environment(\.dismiss) private var dismiss
    @Environment(\.bookClose) private var bookClose
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.lg) {
                BookCoverView(book: book)
                    .frame(width: Spacing.hero * 2)

                Text(book.title)
                    .tText(.sectionTitle)
                    .multilineTextAlignment(.center)

                Text(book.author)
                    .tText(.secondary)

                Text("MOBI reader is coming soon.")
                    .tText(.body)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Spacing.lg)
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.groupedCanvas)
            .navigationTitle("MOBI Reader")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { closeBook(bookClose, orDismiss: dismiss) }
                }
            }
        }
        .onAppear {
            book.lastOpenedDate = .now
            try? modelContext.save()
        }
    }
}
