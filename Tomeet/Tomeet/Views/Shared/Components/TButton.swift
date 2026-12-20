import SwiftUI

/// 全 App 统一的文字按钮。
///
/// 样式交给系统 `.borderedProminent` / `.bordered`：按压态、禁用态、Dynamic Type
/// 与无障碍都由系统负责。`controlSize(.large)` 让命中区达到 44pt 下限。
struct TButton: View {
    enum Style {
        /// 实心主按钮 —— 页面里最重要的动作。
        case primary
        /// 描边次按钮 —— 次要动作。
        case secondary
    }

    private let title: LocalizedStringKey
    private let style: Style
    private let action: () -> Void

    init(_ title: LocalizedStringKey, style: Style, action: @escaping () -> Void) {
        self.title = title
        self.style = style
        self.action = action
    }

    var body: some View {
        switch style {
        case .primary:
            base
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentFill)
        case .secondary:
            base
                .buttonStyle(.bordered)
                .tint(Theme.accent)
        }
    }

    private var base: some View {
        Button(action: action) {
            Text(title)
                .font(.app(.headline, weight: .semibold))
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
    }
}

/// 圆形图标按钮（如聊天输入条的发送键）。44pt 命中区由 `.controlSize(.large)` 提供。
struct TIconButton: View {
    private let systemName: String
    private let isEnabled: Bool
    private let action: () -> Void

    init(systemName: String, isEnabled: Bool = true, action: @escaping () -> Void) {
        self.systemName = systemName
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .tIcon(.body, weight: .bold)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .tint(Theme.accentFill)
        .disabled(!isEnabled)
    }
}

/// 自绘内容按钮的按压反馈。
///
/// `buttons.md › Best practices`：自定义按钮必须有按压态，否则会让人怀疑点击是否生效。
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}
