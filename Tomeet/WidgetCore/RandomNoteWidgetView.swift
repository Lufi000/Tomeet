import SwiftUI
import WidgetKit

/// 小组件的视觉令牌。前景使用语义色随浅色/深色/透明外观自适应。
/// 强调色与主 App 的 `Theme.accent` 保持同值（Widget 是独立 target，不能直接引用 App 模块）。
enum RandomNotePalette {
    static func ink(_ scheme: ColorScheme) -> Color {
        .primary
    }

    static func secondaryInk(_ scheme: ColorScheme) -> Color {
        .secondary
    }

    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(0x7CC8A0) : rgb(0x2C6A4E)
    }

    static func marker(_ color: WidgetNoteColor?, _ scheme: ColorScheme) -> Color {
        switch color {
        case .yellow: scheme == .dark ? rgb(0xF2C14E) : rgb(0xD9A93B)
        case .green: scheme == .dark ? rgb(0x7CC8A0) : rgb(0x4E8A5A)
        case .blue: scheme == .dark ? rgb(0x7FB2E5) : rgb(0x4C7FB8)
        case .pink: scheme == .dark ? rgb(0xE58FB0) : rgb(0xC4678D)
        case nil: accent(scheme)
        }
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// 小组件背景：与系统日历小组件同值（浅色纯白 / 深色 #1C1C1E），平铺无渐变、无内阴影。
/// Widget 容器与 DEBUG 快照宿主共用。
struct RandomNoteWidgetBackground: View {
    var body: some View {
        Rectangle()
            .fill(Color(.secondarySystemGroupedBackground))
    }
}

/// 中等尺寸小组件的主体内容。按钮外观抽成共享视图，让快照预览与真实 Widget 保持一致。
///
/// 版式向系统日历小组件看齐：顶部小号大写眉题 + 日期（强调色克制、只落在眉题），
/// 中段是强字重引文 + 细色条（对应日历事件色条），底部一行书名为弱元信息。
struct RandomNoteCardView<ShuffleButton: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let note: WidgetNote
    private let shuffleButton: ShuffleButton

    init(note: WidgetNote, @ViewBuilder shuffleButton: () -> ShuffleButton) {
        self.note = note
        self.shuffleButton = shuffleButton()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(kindLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.9)
                    .textCase(.uppercase)
                    .foregroundStyle(RandomNotePalette.accent(colorScheme))
                    .widgetAccentable()
                    .lineLimit(1)

                Spacer(minLength: 8)

                Text(note.date, format: .dateTime.month(.abbreviated).day())
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(RandomNotePalette.secondaryInk(colorScheme))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(note.text)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(RandomNotePalette.ink(colorScheme))
                .lineSpacing(3)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(RandomNotePalette.marker(note.color, colorScheme))
                        .frame(width: 3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)

            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: 8) {
                Text(note.bookTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RandomNotePalette.secondaryInk(colorScheme))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                shuffleButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var kindLabel: LocalizedStringKey {
        switch note.kind {
        case .highlight: "Highlight"
        case .reflection: "Reflection"
        }
    }
}

struct RandomNoteShuffleLabel: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(RandomNotePalette.accent(colorScheme))
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            .widgetAccentable()
    }
}

struct RandomNoteEmptyView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 8)

            Text("No Notes Yet")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(RandomNotePalette.ink(colorScheme))
                .lineLimit(2)

            Text("Highlight a line or write a reflection — a random note will appear here.")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(RandomNotePalette.secondaryInk(colorScheme))
                .lineSpacing(2)
                .lineLimit(3)
                .padding(.top, 6)

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct RandomNotePlaceholderView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(RandomNotePalette.secondaryInk(colorScheme).opacity(0.28))
                    .frame(width: 64, height: 8)
                Spacer(minLength: 8)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(RandomNotePalette.secondaryInk(colorScheme).opacity(0.18))
                    .frame(width: 36, height: 8)
            }

            Spacer(minLength: 8)

            Text("A note from your reading will appear here.")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(RandomNotePalette.secondaryInk(colorScheme).opacity(0.72))
                .lineSpacing(3)
                .lineLimit(3)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(RandomNotePalette.secondaryInk(colorScheme).opacity(0.28))
                        .frame(width: 3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 8)

            HStack(alignment: .center, spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(RandomNotePalette.secondaryInk(colorScheme).opacity(0.28))
                    .frame(width: 70, height: 9)
                Spacer(minLength: 8)
                Circle()
                    .fill(RandomNotePalette.secondaryInk(colorScheme).opacity(0.22))
                    .frame(width: 16, height: 16)
                    .frame(width: 30, height: 30)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
