import SwiftUI
import Testing
@testable import Tomeet

struct TextRoleTests {
    @Test func rolesMapToSemanticThemeColors() {
        let primary: Set<TextRole> = [.pageTitle, .sectionTitle, .cellTitle, .body, .quote, .button]
        let secondary: Set<TextRole> = [.pageSubtitle, .secondary, .meta, .hint]
        for role in TextRole.allCases {
            if primary.contains(role) {
                #expect(role.color == Theme.ink, "\(role) 应当用主文字色")
            } else if secondary.contains(role) {
                #expect(role.color == Theme.inkSecondary, "\(role) 应当用次要文字色（≥ 4.5:1）")
            }
        }
    }

    @Test func rolesUseStandardDynamicTypeStyles() {
        #expect(TextRole.pageTitle.textStyle == .largeTitle)
        #expect(TextRole.sectionTitle.textStyle == .title2)
        #expect(TextRole.cellTitle.textStyle == .headline)
        #expect(TextRole.body.textStyle == .body)
        #expect(TextRole.quote.textStyle == .body)
        #expect(TextRole.secondary.textStyle == .subheadline)
        #expect(TextRole.meta.textStyle == .footnote)
    }

    @Test func rolesNeverReachForOffScaleTextStyles() {
        // 锁死可用字阶，防止有人往角色里塞 .system(size:) 或冷门 style
        let allowed: Set<Font.TextStyle> = [
            .largeTitle, .title2, .headline, .body, .subheadline, .footnote,
        ]
        for role in TextRole.allCases {
            #expect(allowed.contains(role.textStyle),
                    "\(role) 用了刻度外的 TextStyle：\(role.textStyle)")
        }
    }

    @Test func onlyQuoteUsesSerifDesign() {
        #expect(TextRole.quote.design == .serif)
        for role in TextRole.allCases where role != .quote {
            #expect(role.design == .default, "\(role) 不该换字体设计")
        }
    }

    @Test func onlyTitlesAndButtonsAreBold() {
        let bold: Set<TextRole> = [.pageTitle, .sectionTitle]
        let semibold: Set<TextRole> = [.cellTitle, .button]
        for role in TextRole.allCases {
            if bold.contains(role) {
                #expect(role.weight == .bold, "\(role) 的字重不对")
            } else if semibold.contains(role) {
                #expect(role.weight == .semibold, "\(role) 的字重不对")
            } else {
                #expect(role.weight == .regular, "\(role) 的字重不对")
            }
        }
    }

    @Test func everyRoleHasADefinedColor() {
        for role in TextRole.allCases {
            #expect(role.color != .clear, "\(role) 没有颜色")
        }
    }
}
