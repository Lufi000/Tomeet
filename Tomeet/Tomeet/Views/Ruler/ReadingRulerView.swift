import SwiftUI
import SwiftData

/// 阅读尺：每本书一根书脊，高度来自与 Growth 共用的 `ReadingMetrics`。
/// 书脊可点选；下面始终有一份等价的文字列表（不依赖空间位置也能读）。
struct ReadingRulerView: View {
    @Environment(\.modelContext) private var context

    @State private var totals: [BookReadingTotal] = []
    @State private var selectedID: UUID?
    @State private var loadFailed = false

    private var selected: BookReadingTotal? {
        totals.first { $0.id == selectedID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                summary

                if totals.isEmpty {
                    emptyState
                } else {
                    ruler
                    if let selected {
                        selectionCaption(selected)
                    }
                    bookList
                }
            }
            .padding(.vertical, Spacing.sm)
        }
        .background(Theme.canvas)
        .navigationTitle("The Long Shelf")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Shelf unavailable", isPresented: $loadFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your reading history couldn't be loaded. Try again in a moment.")
        }
        .task { load() }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("\(totals.count) \(totals.count == 1 ? "book" : "books")")
                .tText(.sectionTitle)
            Text("Each spine is one book's reading time.")
                .tText(.secondary)
        }
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Ruler

    private var ruler: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .bottom, spacing: Spacing.sm) {
                ForEach(totals) { total in
                    Button {
                        selectedID = total.id
                    } label: {
                        VStack(spacing: Spacing.xs) {
                            Text(minutesText(total.seconds))
                                .tText(.meta)

                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .fill(selectedID == total.id ? Theme.accent : Theme.sand)
                                .frame(
                                    width: Spacing.sm,
                                    height: ReadingMetrics.height(for: total, among: totals)
                                )
                        }
                        .frame(width: ReadingMetrics.rulerColumnWidth)
                        .frame(minHeight: ReadingMetrics.minimumHitTarget, alignment: .bottom)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "\(total.title) by \(total.author), \(minutesText(total.seconds)) read"
                    )
                    .accessibilityAddTraits(selectedID == total.id ? .isSelected : [])
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.bottom, Spacing.xs)
        }
        .accessibilityLabel("Reading time by book")
    }

    private func selectionCaption(_ total: BookReadingTotal) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(total.title)
                .tText(.cellTitle)
            Text("\(total.author) · \(minutesText(total.seconds))")
                .tText(.meta)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Text equivalent

    private var bookList: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Every book")
                .tText(.sectionTitle)

            ForEach(totals) { total in
                Button {
                    selectedID = total.id
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text(total.title)
                                .tText(.cellTitle)
                                .lineLimit(2)
                            Text(total.author)
                                .tText(.meta)
                        }
                        Spacer()
                        Text(minutesText(total.seconds))
                            .tText(.meta)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: ReadingMetrics.minimumHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(total.title) by \(total.author), \(minutesText(total.seconds)) read")
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("No reading time yet.")
                .tText(.body)
            Text("Read or listen for a few minutes and your first spine will appear here.")
                .tText(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Data

    private func minutesText(_ seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    private func load() {
        do {
            totals = try ReadingRepository(context: context).bookTotals()
            if selectedID == nil { selectedID = totals.first?.id }
        } catch {
            loadFailed = true
        }
    }
}