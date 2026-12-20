import SwiftUI

/// 空状态：插画 + 可选标题 + 文案 + 可选行动按钮。
///
/// 用系统 `ContentUnavailableView` 承载：布局、层级、VoiceOver 与 Dynamic Type
/// 都按 HIG 处理；插画保留为产品自己的图像资产。
struct TEmptyState<Action: View>: View {
    /// 插画高度取刻度 `xxl` 的 3 倍，随刻度整体缩放。
    private static var illustrationHeight: CGFloat { Spacing.xxl * 3 }

    private let illustration: String
    private let title: LocalizedStringKey?
    private let message: LocalizedStringKey
    private let action: Action

    init(
        illustration: String,
        title: LocalizedStringKey? = nil,
        message: LocalizedStringKey,
        @ViewBuilder action: () -> Action
    ) {
        self.illustration = illustration
        self.title = title
        self.message = message
        self.action = action()
    }

    var body: some View {
        ContentUnavailableView {
            VStack(spacing: Spacing.sm) {
                Image(illustration)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(height: Self.illustrationHeight)
                    .accessibilityHidden(true)
                if let title {
                    Text(title)
                        .font(.app(.title2, weight: .bold))
                        .foregroundStyle(Theme.ink)
                }
            }
        } description: {
            Text(message)
        } actions: {
            action
        }
    }
}

extension TEmptyState where Action == EmptyView {
    init(illustration: String, title: LocalizedStringKey? = nil, message: LocalizedStringKey) {
        self.init(illustration: illustration, title: title, message: message) {
            EmptyView()
        }
    }
}
