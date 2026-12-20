import SwiftUI

/// 角标：封面上的「NEW」与音频标记。
struct TBadge: View {
    private enum Kind {
        case text(LocalizedStringKey)
        case icon(String)
    }

    private let kind: Kind

    private init(kind: Kind) {
        self.kind = kind
    }

    /// 强调色胶囊文字角标，如封面左上角的「NEW」。
    static func text(_ text: LocalizedStringKey) -> TBadge {
        TBadge(kind: .text(text))
    }

    /// 深色半透明圆图标角标，如封面右上角的耳机。
    static func icon(_ systemName: String) -> TBadge {
        TBadge(kind: .icon(systemName))
    }

    var body: some View {
        switch kind {
        case .text(let text):
            Text(text)
                .font(.app(.caption2, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, Spacing.xs)
                .padding(.vertical, Spacing.halfStep)
                .background(Capsule().fill(Theme.accentFill))
                .padding(Spacing.xs)

        case .icon(let systemName):
            Image(systemName: systemName)
                .tIcon(.caption, weight: .semibold)
                .foregroundStyle(Theme.onScrim)
                .padding(Spacing.xs)
                .background(Circle().fill(Theme.scrim))
                .padding(Spacing.xs)
        }
    }
}
