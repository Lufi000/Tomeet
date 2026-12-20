import SwiftUI

/// 阅读器主题。每个主题定义阅读页背景、正文与强调色，以及设置面板预览样式。
///
/// 配色原则（对比度 2026-12 计算，均 ≥ WCAG 4.5:1 / 大字 3:1）：
/// - 正文 / 背景：14.0–21.0:1；强调色 / 背景：5.7–12.7:1（章首标题、小标题、脚注角标）。
/// - 引文正文取正文色 75%（≥ 6.5:1），阅读器顶栏文字取 80%、页码取 70%（≥ 5.5:1）。
enum ReaderTheme: String, Codable, CaseIterable, Identifiable {
    case original
    case quiet
    case paper
    case bold
    case calm
    case focus
    case ink

    var id: String { rawValue }

    /// 主题显示名称。
    var displayName: String {
        switch self {
        case .original: String(localized: "Original")
        case .quiet: String(localized: "Quiet")
        case .paper: String(localized: "Paper")
        case .bold: String(localized: "Bold")
        case .calm: String(localized: "Calm")
        case .focus: String(localized: "Focus")
        case .ink: String(localized: "Ink")
        }
    }

    /// 阅读页背景色（SwiftUI）。
    var backgroundColor: Color {
        switch self {
        case .original: Color(hex: 0xFFFFFF)
        case .quiet: Color(hex: 0xF2F2F7)
        case .paper: Color(hex: 0xF7F1E8)
        case .bold: Color(hex: 0x000000)
        case .calm: Color(hex: 0x1B2320)
        case .focus: Color(hex: 0x211D19)
        case .ink: Color(hex: 0x0D0D0D)
        }
    }

    /// 阅读页文字色（SwiftUI）。nonisolated：后台分页（ChapterPager）也要读。
    nonisolated var textColor: Color {
        switch self {
        case .original: Color(hex: 0x1C1C1E)
        case .quiet: Color(hex: 0x1C1C1E)
        case .paper: Color(hex: 0x2A211B)
        case .bold: Color(hex: 0xFFFFFF)
        case .calm: Color(hex: 0xE6EDE9)
        case .focus: Color(hex: 0xEDE5DC)
        case .ink: Color(hex: 0xE8E8E8)
        }
    }

    /// 章节小标题 / 强调色（SwiftUI）。nonisolated：后台分页（ChapterPager）也要读。
    nonisolated var accentColor: Color {
        switch self {
        case .original: Color(hex: 0x2C6A4E)
        case .quiet: Color(hex: 0x2C6A4E)
        case .paper: Color(hex: 0x2C6A4E)
        case .bold: Color(hex: 0xF0C36B)
        case .calm: Color(hex: 0x8FC7A8)
        case .focus: Color(hex: 0xD9A66C)
        case .ink: Color(hex: 0x7CC8A0)
        }
    }

    /// 深色主题：决定阅读器状态栏 / 选择菜单的明暗。
    var isDark: Bool {
        switch self {
        case .original, .quiet, .paper: return false
        case .bold, .calm, .focus, .ink: return true
        }
    }

    /// 设置面板预览卡片是否需要深色描边/文字（浅色主题在浅色面板上要可见）。
    var previewUsesDarkAccents: Bool { !isDark }
}

// MARK: - Color helper

private extension Color {
    nonisolated init(hex: UInt) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
