import SwiftUI
import Testing
@testable import Tomeet

/// 钉住 UI 字体工厂的契约：系统默认设计（SF Pro），不用 `Font.custom`，不用固定字号。
///
/// SwiftUI 的 `Font` 无法反查成 `UIFont`，所以直接扫工厂源码 —— 与
/// `DesignSystemGuardTests` 同样的做法。
struct AppFontTests {
    /// 平台契约：系统提供衬线设计（New York），引文角色才有意义。
    @Test func systemProvidesSerifDesignForQuotes() throws {
        let base = UIFont.systemFont(ofSize: 17, weight: .regular)
        let serifDescriptor = try #require(
            base.fontDescriptor.withDesign(.serif),
            "系统不再提供 serif design —— 引文角色（.quote）的前提没了"
        )
        let serif = UIFont(descriptor: serifDescriptor, size: 17)
        #expect(serif.fontName != base.fontName, "serif 与默认字体解析到了同一支")
    }

    @Test func appFontFactoryStaysOnSystemDesign() throws {
        let factory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // TomeetTests
            .deletingLastPathComponent()   // Tomeet
            .appendingPathComponent("Tomeet/Theme/AppFont.swift")
        let source = try String(contentsOf: factory, encoding: .utf8)

        #expect(source.contains("design: Font.Design = .default"),
                "Font.app 的默认设计应当回到系统默认（SF Pro）")
        #expect(source.contains(".system(style, design: design, weight: weight)"),
                "Font.app 不再走 .system(_:design:weight:)")

        #expect(!source.contains("Font.custom("),
                """
                Font.app 用了 Font.custom。它找不到字体时不抛错也不返回 nil，\
                会静默回落到 Helvetica。
                """)

        #expect(!source.contains(".system(size:"),
                "Font.app 用了固定字号，会丢掉 Dynamic Type")
    }
}
