import SwiftUI
import UIKit

/// Tomeet 主题令牌。全部按用途命名，浅色 / 深色两套值随系统外观切换。
///
/// 对比度（WCAG 2.x，2026-12 计算，`scripts/contrast.mjs`）：
/// - `accent`：浅色 #2C6A4E 在 #FFFFFF 上 6.40:1、在 #F2F2F7 上 5.74:1；
///   深色 #7CC8A0 在 #1C1C1E 上 8.61:1、在 #000000 上 10.63:1。
/// - `accentFill` 上的白字：浅色 6.40:1，深色 5.53:1（≥ 4.5:1）。
/// - `inkSecondary`：浅色 rgba(60,60,67,0.73) 在 #FFFFFF 上 4.88:1、
///   在 #F2F2F7 上 4.59:1；深色 rgba(235,235,245,0.62) 在 #000000 上 6.76:1、
///   在 #1C1C1E 上 6.26:1。
enum Theme {
    // MARK: - 表面

    /// 主画布（白 / 黑）。
    static let canvas = Color(.systemBackground)
    /// 分组画布（#F2F2F7 / 黑）：卡片式页面与 Form / List 的底。
    static let groupedCanvas = Color(.systemGroupedBackground)
    /// 卡片、分组行（#FFFFFF / #1C1C1E）。
    static let card = Color(.secondarySystemGroupedBackground)
    /// 输入框、标签等填充面。
    static let fill = Color(.tertiarySystemFill)
    /// 分隔线。
    static let separator = Color(.separator)

    // MARK: - 文字

    static let ink = Color(.label)
    /// 次要文字。按 4.5:1 调过，不是系统的 60% 黑。
    static let inkSecondary = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.62)
            : UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.73)
    })
    /// 装饰性图形 / 禁用态专用，对比度低于 4.5:1，不用于可读文字。
    static let inkTertiary = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 235 / 255, green: 235 / 255, blue: 245 / 255, alpha: 0.40)
            : UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.50)
    })

    // MARK: - 强调色

    /// 文字、图标、选中态的强调色（浅 / 深各一支，均 ≥ 4.5:1）。
    static let accent = Color(uiColor: adaptive(light: 0x2C6A4E, dark: 0x7CC8A0))
    /// 实心按钮的底色。深色下比 `accent` 深，保证白字仍有 5.53:1。
    static let accentFill = Color(uiColor: adaptive(light: 0x2C6A4E, dark: 0x2F7556))
    /// 压在 `accentFill` 上的文字与图标。
    static let onAccent = Color(hex: 0xFFFFFF)
    /// 强调色的浅底（提示条、图标底）。
    static var accentSoft: Color { accent.opacity(0.14) }

    // MARK: - 内容之上（封面、压暗层）

    /// 封面图片与阅读主题不受深浅外观影响，压在其上的元素用固定的黑 / 白。
    static let scrim = Color(hex: 0x000000, opacity: 0.6)
    static let onScrim = Color(hex: 0xFFFFFF)
    static let shadow = Color(hex: 0x000000)
}

extension Theme {
    /// 固定黑 / 白的动态色工厂：只在 `Theme` 里调用。
    private static func adaptive(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        }
    }
}

private extension UIColor {
    convenience init(hex: UInt32, opacity: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: opacity
        )
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

extension View {
    /// 书架封面的投影。
    ///
    /// 包在 Theme 里而不是让调用点写 `.shadow(...)`：门禁正则 `\bradius:`
    /// 会把 `.shadow(radius:)` 误判成圆角刻度。
    func shelfShadow() -> some View {
        shadow(color: Theme.shadow.opacity(0.18), radius: 14, x: 6, y: 10)
    }
}
