import SwiftUI

/// 文字角色：字体 + 颜色的三元组。
///
/// 角色只保证「层级在整套界面里一致」；字号全部落在 iOS 标准 Dynamic Type 字阶上，
/// 系统会根据用户的字号设置自动缩放。
enum TextRole: CaseIterable {
    /// 页面大标题。
    case pageTitle
    /// 页面大标题下的引导语。
    case pageSubtitle
    /// 区块标题、空状态标题。
    case sectionTitle
    /// 列表行 / 卡片里的标题。
    case cellTitle
    /// 正文、AI 回复。
    case body
    /// 书里的引文（Note 页）：正文大小，衬线体。
    case quote
    /// 描述、副标题、作者。
    case secondary
    /// 进度、日期、作者等元信息。
    case meta
    /// 占位符、辅助说明。
    case hint
    /// 按钮文字。颜色通常由按钮样式决定（`.tText(.button, color:)`）。
    case button

    var textStyle: Font.TextStyle {
        switch self {
        case .pageTitle:                       return .largeTitle
        case .pageSubtitle, .secondary:        return .subheadline
        case .sectionTitle:                    return .title2
        case .cellTitle, .button:              return .headline
        case .body, .quote:                    return .body
        case .meta, .hint:                     return .footnote
        }
    }

    var weight: Font.Weight {
        switch self {
        case .pageTitle, .sectionTitle:        return .bold
        case .cellTitle, .button:              return .semibold
        case .pageSubtitle, .body, .quote,
             .secondary, .meta, .hint:         return .regular
        }
    }

    /// 只有引文用衬线体 —— 那是书里的字，与界面的字分开。
    var design: Font.Design {
        switch self {
        case .quote: return .serif
        default:     return .default
        }
    }

    var color: Color {
        switch self {
        case .pageTitle, .sectionTitle, .cellTitle,
             .body, .quote, .button:           return Theme.ink
        case .pageSubtitle, .secondary,
             .meta, .hint:                     return Theme.inkSecondary
        }
    }
}

extension View {
    /// 用法：`.tText(.pageTitle)`
    ///
    /// **字号、字重、字形不可覆盖** —— 那正是角色存在的意义。
    /// 颜色可覆盖（角色默认色不适用时）：`.tText(.button, color: Theme.onAccent)`
    func tText(_ role: TextRole, color: Color? = nil) -> some View {
        self
            .font(.app(role.textStyle, weight: role.weight, design: role.design))
            .foregroundStyle(color ?? role.color)
    }
}
