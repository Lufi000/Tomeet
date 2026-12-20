import SwiftUI

/// 迷你播放条：钉在标签栏上方，显示正在听的书 + 进度 + 播放/暂停。
/// 浮在内容之上，用材质底与圆角（`materials.md`：材质属于浮动功能层）。
/// 左侧信息区与右侧播放键是两个独立的可点区域，VoiceOver 都能到达。
struct NowPlayingBar: View {
    @Environment(AudioPlayerService.self) private var player
    let onExpand: () -> Void

    var body: some View {
        if player.isNowPlayingBarVisible {
            bar
        }
    }

    private var bar: some View {
        HStack(spacing: Spacing.sm) {
            Button {
                if player.currentBook != nil {
                    onExpand()
                }
            } label: {
                HStack(spacing: Spacing.sm) {
                    if let book = player.currentBook {
                        BookCoverView(book: book)
                            .frame(width: Spacing.xl)
                        VStack(alignment: .leading, spacing: Spacing.halfStep) {
                            Text(book.title)
                                .tText(.cellTitle)
                                .lineLimit(1)
                            Text("Audiobook · \(book.author)")
                                .tText(.meta)
                                .lineLimit(1)
                        }
                    } else {
                        ProgressView()
                            .tint(Theme.accent)
                            .controlSize(.small)
                        Text("Loading…")
                            .tText(.secondary)
                    }
                    Spacer(minLength: Spacing.xs)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .disabled(player.currentBook == nil)
            .accessibilityLabel(expandLabel)

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.state == .playing ? "pause.circle.fill" : "play.circle.fill")
                    .tIcon(.title2)
                    .foregroundStyle(Theme.accent)
                    .frame(
                        width: ReadingStats.minimumHitTarget,
                        height: ReadingStats.minimumHitTarget
                    )
            }
            .buttonStyle(.pressable)
            .disabled(player.currentBook == nil)
            .accessibilityLabel(player.state == .playing ? "Pause" : "Play")
        }
        .padding(.horizontal, Spacing.sm)
        .frame(minHeight: Spacing.xxl)
        .background {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .fill(.regularMaterial)
                // 底部细进度条：scaleEffect 按 leading 锚点伸缩
                Theme.accent
                    .frame(height: Spacing.halfStep)
                    .scaleEffect(x: progressFraction, anchor: .leading)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .shadow(color: Theme.shadow.opacity(0.12), radius: 8, y: 2) // design-system-exempt: 阴影模糊半径，与圆角刻度无关
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.bottom, Spacing.xs)
    }

    private var expandLabel: String {
        if let book = player.currentBook {
            return String(localized: "Now playing: \(book.title). Open player.")
        }
        return String(localized: "Loading audiobook")
    }

    private var progressFraction: Double {
        guard player.duration > 0 else { return 0 }
        return min(max(player.currentTime / player.duration, 0), 1)
    }
}
