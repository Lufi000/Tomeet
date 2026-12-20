import SwiftUI

/// 首页的横向书架：封面在上、书名作者在下，点任意一本直接打开。
///
/// 列宽随 Dynamic Type 放大，长书名换行不截断。
/// 每张封面把全局坐标通过 preference 上报，翻开动效从原位起飞。
struct BookCarouselView: View {
    let books: [Book]
    let onOpen: (Book) -> Void

    @ScaledMetric(relativeTo: .body) private var itemWidth: CGFloat = 140

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Spacing.sm) {
                ForEach(books) { book in
                    Button {
                        onOpen(book)
                    } label: {
                        item(book)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityLabel(for: book))
                    .accessibilityHint("Opens the book")
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, Spacing.md)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    private func item(_ book: Book) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            BookCoverView(book: book, style: .shelf)
                .frame(width: itemWidth)
                .shelfShadow()
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: BookCoverFramePreferenceKey.self,
                            value: [book.id: proxy.frame(in: .global)]
                        )
                    }
                }
                .overlay(alignment: .topLeading) {
                    if book.showsNewBadge { TBadge.text("NEW") }
                }
                .overlay(alignment: .topTrailing) {
                    if book.hasAudio { TBadge.icon("headphones") }
                }

            Text(book.title)
                .tText(.cellTitle)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(book.author)
                .tText(.meta)
                .lineLimit(1)
            if let progress = book.progressText {
                Text("\(progress) read")
                    .tText(.meta, color: Theme.accent)
            }
        }
        .frame(width: itemWidth, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func accessibilityLabel(for book: Book) -> String {
        var parts = [String(localized: "\(book.title), by \(book.author)")]
        if let progress = book.progressText {
            parts.append(String(localized: "\(progress) read"))
        }
        if book.hasAudio {
            parts.append(String(localized: "has audiobook"))
        }
        return parts.joined(separator: ", ")
    }
}
