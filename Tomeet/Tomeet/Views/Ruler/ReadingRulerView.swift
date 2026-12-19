import SwiftUI
import SwiftData

/// 阅读尺：已读完的书按真实厚度横向排开，上方是厘米刻度与下一个目标线。
///
/// 布局与换算全部交给 `RulerView` / `RulerLayout` / `ReadingMetrics`，
/// 这里只负责取数（SwiftData → `GrowthBookInput`）和一份不依赖空间位置的文字列表。
struct ReadingRulerView: View {
    @Environment(BookOpening.self) private var bookOpening

    @Query private var books: [Book]
    @Query private var reflections: [Reflection]

    private var inputs: [GrowthBookInput] {
        GrowthAdapter.inputs(books: books, reflections: reflections)
    }

    private var finishedInputs: [GrowthBookInput] {
        inputs.filter(\.isFinished)
    }

    private var rulerBooks: [RulerBook] {
        GrowthAdapter.rulerBooks(from: inputs)
    }

    private var nextGoalCM: Double? {
        GrowthAdapter.nextHeightGoalCM(for: inputs)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                summary

                if rulerBooks.isEmpty {
                    emptyState
                } else {
                    RulerView(
                        books: rulerBooks,
                        nextGoalCM: nextGoalCM,
                        onOpenBook: open
                    )

                    bookList
                }
            }
            .padding(.vertical, Spacing.sm)
        }
        .background(Theme.canvas)
        .navigationTitle("The Long Shelf")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("\(rulerBooks.count) \(rulerBooks.count == 1 ? "book" : "books") finished")
                .tText(.sectionTitle)
            Text("Each spine is one finished book, to scale. Thickness is estimated from page count; books without page data use 1.8 cm.")
                .tText(.secondary, color: Theme.ink)
        }
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Text equivalent

    private var bookList: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Every finished book")
                .tText(.sectionTitle)

            ForEach(finishedInputs) { input in
                Button {
                    open(id: input.id)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text(input.title)
                                .tText(.cellTitle)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(spineText(input))
                                .tText(.meta, color: Theme.ink)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .tIcon(IconRole.badge)
                            .foregroundStyle(Theme.inkSecondary)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: ReadingStats.minimumHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(input.title), \(spineText(input))")
                .accessibilityHint("Double tap to open this book")
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private func spineText(_ input: GrowthBookInput) -> String {
        let cm = ReadingMetrics.centimetersText(ReadingMetrics.thicknessCM(for: input))
        return input.pageCount == nil ? "Spine \(cm) cm · estimated" : "Spine \(cm) cm"
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("No finished books yet.")
                .tText(.body)
            Text("Finish a book and its spine will appear here, measured against the next goal.")
                .tText(.secondary, color: Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Open

    private func open(_ book: RulerBook) {
        open(id: book.id)
    }

    private func open(id: UUID) {
        guard let book = books.first(where: { $0.id == id }) else { return }
        bookOpening.open(book, from: nil)
    }
}