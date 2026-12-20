import SwiftUI

/// 书架单元：封面在上、书名作者在下 —— 书架上最常见的阅读顺序。
struct BookGridCell: View {
    let book: Book
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button(action: onOpen) {
                BookCoverView(book: book, style: .shelf)
                    .shelfShadow()
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: BookCoverFramePreferenceKey.self,
                                value: [book.id: proxy.frame(in: .global)]
                            )
                        }
                    }
            }
            .buttonStyle(.pressable)
            .overlay(alignment: .topLeading) {
                if book.showsNewBadge { TBadge.text("NEW") }
            }
            .overlay(alignment: .topTrailing) {
                if book.hasAudio { TBadge.icon("headphones") }
            }
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Opens the book")

            Text(book.title)
                .tText(.cellTitle)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(book.author)
                .tText(.meta)
                .lineLimit(1)

            HStack(spacing: Spacing.xs) {
                if let progress = book.progressText {
                    Text(progress)
                        .tText(.meta)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                if book.needsDownloadIcon {
                    Image(systemName: "icloud")
                        .tIcon(IconRole.badge)
                        .foregroundStyle(Theme.inkSecondary)
                        .accessibilityLabel("Not downloaded")
                }
                Menu {
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .tIcon(IconRole.control)
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(
                            width: ReadingStats.minimumHitTarget,
                            height: ReadingStats.minimumHitTarget
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More actions for \(book.title)")
            }
        }
    }

    private var accessibilityLabel: String {
        var parts = [String(localized: "\(book.title), by \(book.author)")]
        if let progress = book.progressText {
            parts.append(String(localized: "\(progress) read"))
        }
        if book.showsNewBadge {
            parts.append(String(localized: "new"))
        }
        return parts.joined(separator: ", ")
    }
}
