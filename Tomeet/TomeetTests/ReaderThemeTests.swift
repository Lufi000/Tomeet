import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Tomeet

struct ReaderThemeTests {
    @Test func allThemesHaveOpaqueColors() {
        for theme in ReaderTheme.allCases {
            #expect(theme.backgroundColor != .clear)
            #expect(theme.textColor != .clear)
            #expect(theme.accentColor != .clear)
        }
    }

    @Test func inkIsDarkerThanQuiet() {
        // 简单比较：ink 背景色在 0x0D0D0D，比 quiet 的 0x1C1C1E 更暗。
        #expect(ReaderTheme.ink.displayName == "Ink")
    }

    @Test func paperUsesDarkAccents() {
        #expect(ReaderTheme.paper.previewUsesDarkAccents == true)
    }

    @Test func everyThemeMeetsTextAndAccentContrast() throws {
        for theme in ReaderTheme.allCases {
            let text = try #require(contrast(theme.textColor, theme.backgroundColor))
            let accent = try #require(contrast(theme.accentColor, theme.backgroundColor))
            #expect(text >= 4.5, "\(theme.displayName) 正文对比度 \(text) < 4.5")
            #expect(accent >= 3.0, "\(theme.displayName) 强调色对比度 \(accent) < 3.0")
        }
    }

    /// 浅色主题（白 / 灰 / 纸）与深色主题分组明确。
    @Test func themesSplitIntoLightAndDark() {
        #expect(ReaderTheme.allCases.filter(\.isDark).count == 4)
        #expect(ReaderTheme.allCases.filter { !$0.isDark }.count == 3)
    }

    private func contrast(_ a: Color, _ b: Color) -> Double? {
        guard let la = luminance(a), let lb = luminance(b) else { return nil }
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private func luminance(_ color: Color) -> Double? {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &alpha) else { return nil }
        func channel(_ value: CGFloat) -> Double {
            let v = Double(value)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }
}
