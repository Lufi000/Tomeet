import SwiftUI

/// 阅读尺子：已读完的书按真实厚度横向排开，上方是厘米刻度与下一个目标线。
///
/// - 只摆已读完的书，所以总长与成长页的累计高度严格一致。
/// - 每根书脊至少 44pt 宽（最薄 1.1cm × 40pt/cm）。
/// - 书脊本身是一个 Button：点击弹出详情，「打开这本书」交给调用方。
struct RulerView: View {
    let books: [RulerBook]
    let nextGoalCM: Double?
    /// 传 nil 时详情页不显示“打开这本书”—— 尺子也可以只作为空间概览。
    var onOpenBook: ((RulerBook) -> Void)?

    @ScaledMetric(relativeTo: .body) private var baseSpineHeight: CGFloat = Spacing.hero + Spacing.xl + Spacing.lg
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selected: RulerBook?

    init(
        books: [RulerBook],
        nextGoalCM: Double? = nil,
        onOpenBook: ((RulerBook) -> Void)? = nil
    ) {
        self.books = books
        self.nextGoalCM = nextGoalCM
        self.onOpenBook = onOpenBook
    }

    private var finishedBooks: [RulerBook] {
        books.filter(\.isFinished)
    }

    private var spineHeight: CGFloat {
        // 常规宽度（横屏 / iPad）给书脊多一点高度，文字和点击区都更从容。
        horizontalSizeClass == .regular ? baseSpineHeight * 1.25 : baseSpineHeight
    }

    private var tickBandHeight: CGFloat {
        Spacing.lg + Spacing.xs
    }

    private var rulerHeight: CGFloat {
        spineHeight + tickBandHeight
    }

    private var goalX: CGFloat? {
        nextGoalCM.map { RulerLayout.leadingInset + CGFloat($0) * RulerLayout.pointsPerCM }
    }

    private var contentWidth: CGFloat {
        let booksEdge = RulerLayout.totalWidth(finishedBooks)
        let edge = max(booksEdge, goalX ?? 0)
        // 末尾留出目标标签的位置，避免「目标 40 厘米」被屏幕边缘裁掉。
        return edge + Spacing.hero * 2
    }

    /// 刻度每 10 厘米一条，最后一根要能盖住内容右边缘。
    private var rightEdgeCM: Int {
        let reach = (contentWidth - RulerLayout.leadingInset) / RulerLayout.pointsPerCM
        return max(10, Int((reach / 10).rounded(.up)) * 10)
    }

    var body: some View {
        ScrollView(.horizontal) {
            ZStack(alignment: .topLeading) {
                tickMarks
                    .accessibilityHidden(true)

                if let goalX, let nextGoalCM {
                    goalMarker(at: goalX, goalCM: nextGoalCM)
                }

                bookSpines
            }
            .frame(width: contentWidth, height: rulerHeight, alignment: .topLeading)
        }
        .defaultScrollAnchor(.leading)
        .scrollIndicators(.hidden)
        .accessibilityLabel("Reading ruler. Scroll horizontally to see every spine.")
        .sheet(item: $selected) { book in
            RulerBookDetail(book: book, onOpen: onOpenBook.map { open in
                {
                    open(book)
                    selected = nil
                }
            })
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - 刻度

    private var tickMarks: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: 0, through: rightEdgeCM, by: 10)), id: \.self) { cm in
                let x = RulerLayout.leadingInset + CGFloat(cm) * RulerLayout.pointsPerCM

                Text("\(cm)")
                    .tText(.meta, color: Theme.ink)
                    .fixedSize()
                    .position(x: x, y: Spacing.sm)

                Rectangle()
                    .fill(Theme.inkSecondary)
                    .frame(width: 1, height: Spacing.sm)
                    .position(x: x, y: Spacing.lg)
            }
        }
        .frame(width: contentWidth, height: rulerHeight, alignment: .topLeading)
    }

    // MARK: - 目标线

    private func goalMarker(at x: CGFloat, goalCM: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Theme.accent)
                .frame(width: 1, height: rulerHeight)
                .position(x: x, y: rulerHeight / 2)

            Text("Goal \(ReadingMetrics.centimetersText(goalCM)) cm")
                .tText(.meta, color: Theme.ink)
                .fixedSize()
                .position(x: x + Spacing.xl, y: Spacing.sm)
                .accessibilityLabel("Next goal: \(ReadingMetrics.centimetersText(goalCM)) centimeters of reading")
        }
        .frame(width: contentWidth, height: rulerHeight, alignment: .topLeading)
    }

    // MARK: - 书脊

    private var bookSpines: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(finishedBooks) { book in
                spine(book)
            }

            if finishedBooks.isEmpty {
                Text("Finish a book and its spine will grow here.")
                    .tText(.body, color: Theme.ink)
                    .padding(.leading, RulerLayout.leadingInset)
                    .padding(.bottom, Spacing.sm)
            }
        }
        .frame(width: contentWidth, height: rulerHeight, alignment: .bottomLeading)
    }

    private func spine(_ book: RulerBook) -> some View {
        let width = RulerLayout.spineWidth(book)

        return Button {
            selected = book
        } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(Theme.fill)

                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(Theme.separator, lineWidth: 1)

                if !dynamicTypeSize.isAccessibilitySize {
                    // 竖排书名：先按可用高度截断，再旋转，避免长书名溢出到邻书。
                    Text(book.title)
                        .tText(.meta, color: Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: spineHeight - Spacing.lg, alignment: .center)
                        .rotationEffect(.degrees(-90))
                        .frame(width: width, height: spineHeight - Spacing.lg)
                        .padding(.bottom, Spacing.xs)
                }
            }
            .frame(width: width, height: spineHeight)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(book.accessibilityLabel)
        .accessibilityHint("Double-tap for details")
    }
}

// MARK: - 详情

private struct RulerBookDetail: View {
    let book: RulerBook
    let onOpen: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(book.title)
                .tText(.pageTitle)
                .lineLimit(2)

            Text(detailText)
                .tText(.body)

            if let onOpen {
                TButton("Open this book", style: .primary, action: onOpen)
            }

            TButton("Close", style: .secondary) { dismiss() }

            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.canvas)
    }

    private var detailText: String {
        let thickness = String(localized: "Spine \(ReadingMetrics.centimetersText(book.thicknessCM)) cm")
        guard !book.isFinished else {
            return String(localized: "\(thickness) · Finished")
        }
        return String(localized: "\(thickness) · \(Int((book.progress * 100).rounded()))% read")
    }
}