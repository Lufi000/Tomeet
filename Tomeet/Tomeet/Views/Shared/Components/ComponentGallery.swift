import SwiftUI

/// 设计系统活文档。仅 `#Preview`，不参与 App 运行。
///
/// 改 `Metrics.swift` / `Theme.swift` 任一个值，回到这里就能立刻看到全局效果。
struct ComponentGallery: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                section("TText 文字角色") { textRoles }
                section("TIcon 图标尺寸") { iconRoles }
                section("TButton") { buttons }
                section("TBadge") { badges }
                section("TCard") { cards }
                section("TEmptyState") { emptyStates }
            }
            .padding(Spacing.md)
        }
        .background(Theme.groupedCanvas)
    }

    // MARK: - 分组容器

    private func section<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title)
                .tText(.hint)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 各组件

    private var textRoles: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Page Title").tText(.pageTitle)
            Text("Page subtitle").tText(.pageSubtitle)
            Text("Section Title").tText(.sectionTitle)
            Text("Cell Title").tText(.cellTitle)
            Text("Body — paragraphs, list rows, AI replies").tText(.body)
            Text("“A line worth keeping.”").tText(.quote)
            Text("Secondary — descriptions, subtitles").tText(.secondary)
            Text("Meta — progress, dates").tText(.meta)
            Text("Hint — placeholders, helper text").tText(.hint)
            Text("Button Role").tText(.button)
        }
    }

    private var iconRoles: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "xmark.circle.fill").tIcon(IconRole.badge)
            Image(systemName: "xmark.circle.fill").tIcon(IconRole.control)
            Image(systemName: "xmark.circle.fill").tIcon(IconRole.emphasis)
            Image(systemName: "xmark.circle.fill").tIcon(IconRole.display)
        }
        .foregroundStyle(Theme.ink)
    }

    private var buttons: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            TButton("Start Reading", style: .primary) {}
            TButton("Import Book", style: .secondary) {}
            HStack(spacing: Spacing.sm) {
                TIconButton(systemName: "arrow.up") {}
                TIconButton(systemName: "arrow.up", isEnabled: false) {}
            }
        }
    }

    private var badges: some View {
        HStack(spacing: Spacing.md) {
            TBadge.text("NEW")
            TBadge.icon("headphones")
        }
    }

    private var cards: some View {
        HStack(spacing: Spacing.sm) {
            Text("Radius.md").tText(.body).padding(Spacing.md).tCard()
            Text("Radius.xl").tText(.body).padding(Spacing.md).tCard(radius: Radius.xl)
        }
    }

    private var emptyStates: some View {
        TEmptyState(
            illustration: "EmptyStateReading",
            title: "No Books Yet",
            message: "Import a book and meet the mind inside."
        ) {
            TButton("Import Book", style: .primary) {}
        }
    }
}

#Preview("Component Gallery") {
    ComponentGallery()
}
