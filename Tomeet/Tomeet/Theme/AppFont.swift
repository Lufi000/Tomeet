import SwiftUI

extension Font {
    /// 全 App 统一的 UI 字体 —— 系统 SF Pro。
    ///
    /// 走 `.system(_:design:weight:)`：字号直接取 iOS 标准字阶，Dynamic Type 原生支持，
    /// 与系统导航标题、工具栏、表单控件保持同一套度量。阅读内容与引文可以传
    /// `design: .serif`（New York），把「书里的字」和「界面的字」分开。
    ///
    /// **绝对不要改成 `Font.custom`。** 找不到字体时它不抛错也不返回 nil ——
    /// 会静默静默回落到 Helvetica。`AppFontTests` 会拦住这类改动。
    static func app(
        _ style: Font.TextStyle = .body,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> Font {
        .system(style, design: design, weight: weight)
    }
}
