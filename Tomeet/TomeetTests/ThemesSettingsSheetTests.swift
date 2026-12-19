import Testing
@testable import Tomeet

/// 阅读设置面板的字号 +/− 按钮必须够 44pt 可点。
struct ThemesSettingsSheetTests {
    @Test func fontSizeButtonsMeetMinimumTapTarget() {
        let target = ThemesSettingsSheet.ControlMetrics.tapTarget
        #expect(target >= 44, "可点尺寸 \(target)pt 低于 44pt 的最小触控尺寸")
    }
}
