import SwiftUI

/// 复习卡片模式：看线索 → 主动回忆 → 翻面看答案 → 自评「会 / 不会」。
///
/// 动作只用 `TButton`，颜色只用 `Theme`，间距/字号走 `Spacing` / `TextRole`，
/// 进度用系统 `ProgressView`。卡片数据由 `NoteView` 的 `groups` 聚合结果构造。
struct ReviewCardsView: View {
    @Binding var session: ReviewSession
    let canWriteReflection: Bool
    let onWriteReflection: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let flipDuration: Double = 0.32
    /// 与 `Spacing` 刻度同源，并让前后两面高度不随翻面跳动。
    private static var cardMinHeight: CGFloat { Spacing.hero * 4 }

    var body: some View {
        Group {
            if session.cards.isEmpty {
                emptyState
            } else if session.isFinished {
                finishedLayout
            } else {
                reviewLayout
            }
        }
    }

    // MARK: - 布局

    private var reviewLayout: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    header
                    cardArea
                }
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            controls
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.md)
        }
    }

    private var finishedLayout: some View {
        VStack(spacing: 0) {
            ScrollView {
                completionSheet
                    .padding(.horizontal, Spacing.md)
                    .padding(.top, Spacing.lg)
                    .padding(.bottom, Spacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            completionControls
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.md)
        }
    }

    // MARK: - 头部：进度与计数

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Spacing.md) {
                    positionText
                    Spacer(minLength: Spacing.sm)
                    counts
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    positionText
                    counts
                }
            }
            ProgressView(value: Double(session.answeredCount), total: Double(session.totalCount))
                .tint(Theme.accent)
                .accessibilityLabel("Review Progress")
        }
    }

    private var positionText: some View {
        Text(verbatim: "\(session.position) / \(session.totalCount)")
            .tText(.sectionTitle)
            .monospacedDigit()
    }

    private var counts: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            countBlock(title: "Got it", count: session.rememberedCount)
            countBlock(title: "Missed", count: session.forgotCount)
        }
    }

    private func countBlock(title: LocalizedStringKey, count: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.halfStep) {
            Text(verbatim: "\(count)")
                .tText(.cellTitle)
                .monospacedDigit()
            Text(title)
                .tText(.meta)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - 卡片

    @ViewBuilder
    private var cardArea: some View {
        if let card = session.currentCard {
            flipView(for: card)
                .id(card.id)
                .contentShape(Rectangle())
                .onTapGesture {
                    if !session.isRevealed {
                        session.reveal()
                    }
                }
                .animation(.easeInOut(duration: Self.flipDuration), value: session.isRevealed)
        }
    }

    @ViewBuilder
    private func flipView(for card: ReviewCard) -> some View {
        if reduceMotion {
            ZStack {
                frontFace(card)
                    .opacity(session.isRevealed ? 0 : 1)
                    .accessibilityHidden(session.isRevealed)
                backFace(card)
                    .opacity(session.isRevealed ? 1 : 0)
                    .accessibilityHidden(!session.isRevealed)
            }
        } else {
            ReviewFlipCard(isRevealed: session.isRevealed) {
                frontFace(card)
            } back: {
                backFace(card)
            }
        }
    }

    private func frontFace(_ card: ReviewCard) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(kindLabel(card.kind))
                .tText(.meta)

            switch card.front {
            case .quote(let quote):
                markedContent(color: highlightColor(card)) {
                    Text(quote)
                        .tText(.quote)
                }
                Text("Recall the note you wrote on this line.")
                    .tText(.hint)
            case .bookCue:
                if card.kind == .highlight {
                    Text(card.bookTitle)
                        .tText(.sectionTitle)
                    Text("Recall the line you highlighted.")
                        .tText(.hint)
                } else {
                    Text(card.bookTitle)
                        .tText(.sectionTitle)
                    if let rating = card.rating {
                        RatingStars(value: rating)
                    }
                    Text("Recall what you wrote about this book.")
                        .tText(.hint)
                }
            }

            Spacer(minLength: Spacing.lg)
            footer(date: card.date) {
                frontFooter(for: card)
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, minHeight: Self.cardMinHeight, alignment: .topLeading)
        .tCard()
        .accessibilityElement(children: .combine)
    }

    private func backFace(_ card: ReviewCard) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text("Answer")
                    .tText(.meta, color: Theme.accent)
                Spacer(minLength: Spacing.sm)
                Text(kindLabel(card.kind))
                    .tText(.meta)
            }

            switch card.back {
            case .note(let note):
                markedContent(color: Theme.accent) {
                    Text(note)
                        .tText(.body)
                }
            case .quote(let quote):
                markedContent(color: Theme.accent) {
                    Text(quote)
                        .tText(.quote)
                }
                Text("No note yet")
                    .tText(.hint)
            }

            Spacer(minLength: Spacing.lg)
            footer(date: card.date) {
                Text(card.bookTitle)
                    .tText(.meta)
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, minHeight: Self.cardMinHeight, alignment: .topLeading)
        .tCard()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func frontFooter(for card: ReviewCard) -> some View {
        if case .quote = card.front {
            Text(card.bookTitle)
                .tText(.meta)
        }
    }

    private func highlightColor(_ card: ReviewCard) -> Color {
        Color((card.highlightColor ?? .yellow).uiColor)
    }

    /// 沿用阅读页高亮在列表里的左侧色条：引文与批注共用同一套边注线。
    private func markedContent<Content: View>(
        color: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .padding(.leading, Spacing.sm)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(color)
                    .frame(width: Spacing.halfStep)
                    .accessibilityHidden(true)
            }
    }

    private func footer<Leading: View>(
        date: Date,
        @ViewBuilder leading: () -> Leading
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    leading()
                    Spacer(minLength: Spacing.sm)
                    footerDate(date)
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    leading()
                    footerDate(date)
                }
            }
        }
    }

    private func footerDate(_ date: Date) -> some View {
        Text(date.formatted(date: .abbreviated, time: .omitted))
            .tText(.meta)
    }

    private func kindLabel(_ kind: ReviewCard.Kind) -> LocalizedStringKey {
        switch kind {
        case .highlight: "Highlight"
        case .reflection: "Reflection"
        }
    }

    // MARK: - 操作

    private var controls: some View {
        VStack(spacing: Spacing.sm) {
            if session.isRevealed {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.sm) {
                        missedButton
                        rememberedButton
                    }
                    VStack(spacing: Spacing.sm) {
                        missedButton
                        rememberedButton
                    }
                }
            } else {
                TButton("Reveal Answer", style: .primary) {
                    session.reveal()
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var missedButton: some View {
        TButton("Missed", style: .secondary) {
            session.rate(.forgot)
        }
    }

    private var rememberedButton: some View {
        TButton("Got it", style: .primary) {
            session.rate(.remembered)
        }
    }

    // MARK: - 收尾态

    private var completionSheet: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Round Complete")
                .tText(.meta, color: Theme.accent)
            Divider()
            Text(verbatim: "\(session.rememberedCount) / \(session.totalCount)")
                .tText(.pageTitle)
                .monospacedDigit()
            HStack(alignment: .top, spacing: Spacing.lg) {
                countBlock(title: "Got it", count: session.rememberedCount)
                countBlock(title: "Missed", count: session.forgotCount)
            }
            Divider()
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, minHeight: Spacing.hero * 2, alignment: .topLeading)
        .tCard()
        .accessibilityElement(children: .combine)
    }

    private var completionControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.sm) {
                completionButtons
            }
            VStack(spacing: Spacing.sm) {
                completionButtons
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var completionButtons: some View {
        if session.forgotCount > 0 {
            TButton("Start Again", style: .secondary) {
                session.restart()
            }
            TButton("Review Missed", style: .primary) {
                session.restartMissed()
            }
        } else {
            TButton("Start Again", style: .primary) {
                session.restart()
            }
        }
    }

    // MARK: - 空态

    private var emptyState: some View {
        TEmptyState(
            illustration: "EmptyStateReading",
            title: "Nothing to Review Yet",
            message: "Highlights and reflections with text become review cards."
        ) {
            if canWriteReflection {
                TButton("Write a Reflection", style: .primary, action: onWriteReflection)
            }
        }
    }
}

// MARK: - 翻卡片

/// 克制的一张卡翻面：0 → 180° 绕 Y 轴，过了 90° 才切到背面（背面预转 180° 抵消镜像）。
/// 两面都参与布局，翻面时卡片高度不跳。
private struct ReviewFlipCard<Front: View, Back: View>: View, Animatable {
    var angle: Double
    let front: Front
    let back: Back

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    init(isRevealed: Bool, @ViewBuilder front: () -> Front, @ViewBuilder back: () -> Back) {
        self.angle = isRevealed ? 180 : 0
        self.front = front()
        self.back = back()
    }

    var body: some View {
        ZStack {
            front
                .opacity(angle < 90 ? 1 : 0)
                .accessibilityHidden(angle >= 90)
            back
                .opacity(angle >= 90 ? 1 : 0)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                .accessibilityHidden(angle < 90)
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.25)
    }
}
