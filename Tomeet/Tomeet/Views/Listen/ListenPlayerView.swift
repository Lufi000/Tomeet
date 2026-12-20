import SwiftData
import SwiftUI

/// 全屏听书播放器：封面 + 进度 + 控制区。
/// 听书时长统计在 AudioPlayerService 里按播放状态计，这里只管进度写回。
struct ListenPlayerView: View {
    let book: Book
    @Environment(AudioPlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var coverWidth: CGFloat = Spacing.xxl * 3

    @State private var durationMinutes: Int?

    var body: some View {
        VStack(spacing: Spacing.lg) {
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .tIcon(IconRole.control, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                        .frame(
                            width: ReadingStats.minimumHitTarget,
                            height: ReadingStats.minimumHitTarget
                        )
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Close player")
            }

            Spacer(minLength: 0)

            BookCoverView(book: book)
                .frame(width: coverWidth)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .shadow(color: Theme.shadow.opacity(0.2), radius: 16, y: Spacing.xs) // design-system-exempt: 阴影模糊半径，与圆角刻度无关

            VStack(spacing: Spacing.halfStep) {
                Text(book.title)
                    .tText(.sectionTitle)
                    .multilineTextAlignment(.center)
                Text(subtitle)
                    .tText(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, Spacing.md)

            switch player.state {
            case .failed(let message):
                VStack(spacing: Spacing.sm) {
                    Text(message)
                        .tText(.secondary)
                        .multilineTextAlignment(.center)
                    TButton("Try Again", style: .primary) {
                        Task { await player.load(book: book) }
                    }
                }
            default:
                controls
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.bottom, Spacing.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.groupedCanvas.ignoresSafeArea())
        .task {
            await player.load(book: book)
        }
        .task {
            if let catalog = try? InitialLibraryLoader.load(),
               let catalogID = book.catalogID {
                durationMinutes = InitialLibraryLoader.book(for: catalogID, in: catalog)?.audio?.durationMinutes
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                player.saveProgress()
            }
        }
        .onDisappear {
            player.saveProgress()
        }
    }

    private var subtitle: String {
        if let durationMinutes {
            return String(localized: "Audiobook · about \(durationMinutes) min")
        }
        return String(localized: "Audiobook")
    }

    private var controls: some View {
        VStack(spacing: Spacing.md) {
            VStack(spacing: Spacing.halfStep) {
                Slider(
                    value: Binding(
                        get: { player.currentTime },
                        set: { player.seek(to: $0) }
                    ),
                    in: 0...max(player.duration, 1)
                )
                .tint(Theme.accent)
                .accessibilityLabel("Playback position")

                HStack {
                    Text(formatTime(player.currentTime))
                    Spacer()
                    Text("-\(formatTime(max(0, player.duration - player.currentTime)))")
                }
                .tText(.meta)
                .monospacedDigit()
            }

            HStack(spacing: Spacing.xl) {
                Button { player.skip(by: -15) } label: {
                    Image(systemName: "gobackward.15")
                        .tIcon(IconRole.emphasis)
                        .foregroundStyle(Theme.ink)
                        .frame(
                            width: ReadingStats.minimumHitTarget,
                            height: ReadingStats.minimumHitTarget
                        )
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Back 15 seconds")

                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.state == .playing ? "pause.circle.fill" : "play.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(Theme.accent)
                        .frame(width: Spacing.xxl, height: Spacing.xxl)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(player.state == .playing ? "Pause" : "Play")

                Button { player.skip(by: 15) } label: {
                    Image(systemName: "goforward.15")
                        .tIcon(IconRole.emphasis)
                        .foregroundStyle(Theme.ink)
                        .frame(
                            width: ReadingStats.minimumHitTarget,
                            height: ReadingStats.minimumHitTarget
                        )
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Forward 15 seconds")
            }

            Button { player.cycleRate() } label: {
                Text(rateLabel)
                    .font(.app(.subheadline, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(Theme.accent)
            .accessibilityLabel("Playback speed")
            .accessibilityValue(rateLabel)
        }
    }

    private var rateLabel: String {
        // %g：1.25→"1.25x"、2.0→"2x"；1.0 特判为 "1.0x"（与预设标签一致）
        player.rate == 1.0 ? "1.0x" : String(format: "%gx", player.rate)
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
