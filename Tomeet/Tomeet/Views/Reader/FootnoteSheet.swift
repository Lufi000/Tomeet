import SwiftUI

/// 脚注注文面板：在阅读页原地展开注文，不打断正在读的这一页。
struct FootnoteSheet: View {
    let text: String
    let foreground: Color
    let background: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                Text("Footnote")
                    .tText(.sectionTitle, color: foreground)
                Spacer(minLength: 0)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .tIcon(IconRole.control, weight: .semibold)
                        .foregroundStyle(foreground.opacity(0.8))
                        .frame(
                            width: ReadingStats.minimumHitTarget,
                            height: ReadingStats.minimumHitTarget
                        )
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Close")
            }
            ScrollView {
                Text(text)
                    .tText(.body, color: foreground)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(Spacing.md)
        .background(background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
