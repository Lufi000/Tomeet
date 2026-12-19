import SwiftData
import SwiftUI

/// 设置里的二级页面。
enum SettingsRoute: Hashable {
    case library
    case growth
    case ruler
    case stats
    case providers
    case askAI
}

/// 设置：主标签之外的入口都收在这里（参照 Obsidian 的分组列表）。
/// 书架、成长、书架尺、阅读统计、AI 设置与关于。
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var books: [Book]
    /// 打开一本书前先收起设置 sheet（由 RootView 提供）。
    let onOpenBook: (Book) -> Void
    /// 仅截图钩子使用：打开设置时直接进入某个二级页面。
    private let initialRoute: SettingsRoute?
    @State private var path: [SettingsRoute] = []

    init(initialRoute: SettingsRoute? = nil, onOpenBook: @escaping (Book) -> Void) {
        self.initialRoute = initialRoute
        self.onOpenBook = onOpenBook
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Reading") {
                    NavigationLink(value: SettingsRoute.library) {
                        SettingsRow(
                            icon: "books.vertical.fill",
                            title: "Library",
                            subtitle: bookCountText
                        )
                    }

                    NavigationLink(value: SettingsRoute.growth) {
                        SettingsRow(
                            icon: "leaf.fill",
                            title: "Growth",
                            subtitle: "Reading height and animals"
                        )
                    }

                    NavigationLink(value: SettingsRoute.ruler) {
                        SettingsRow(
                            icon: "ruler.fill",
                            title: "The Long Shelf",
                            subtitle: "Finished books as spines, to scale"
                        )
                    }

                    NavigationLink(value: SettingsRoute.stats) {
                        SettingsRow(
                            icon: "chart.bar.fill",
                            title: "Reading Stats",
                            subtitle: "Time, streaks, and ratings"
                        )
                    }
                }

                Section("AI") {
                    NavigationLink(value: SettingsRoute.providers) {
                        SettingsRow(
                            icon: "sparkles",
                            title: "AI Provider",
                            subtitle: "Built-in or your own endpoint"
                        )
                    }

                    NavigationLink(value: SettingsRoute.askAI) {
                        SettingsRow(
                            icon: "bubble.left.and.text.bubble.right.fill",
                            title: "Ask About a Book",
                            subtitle: "Chat with the AI about what you're reading"
                        )
                    }
                }

                Section {
                    LabeledContent("Version", value: Self.version)
                } header: {
                    Text("About")
                } footer: {
                    Text("Reading history, notes, and AI keys stay on this device.")
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: SettingsRoute.self) { route in
                destination(for: route)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if let initialRoute, path.isEmpty {
                    path = [initialRoute]
                }
            }
        }
    }

    @ViewBuilder
    private func destination(for route: SettingsRoute) -> some View {
        switch route {
        case .library:
            LibraryView { book in onOpenBook(book) }
        case .growth:
            GrowthView(onOpenBook: onOpenBook)
        case .ruler:
            ReadingRulerView(onOpenBook: onOpenBook)
        case .stats:
            ReadingStatsView()
        case .providers:
            ProviderSettingsView()
        case .askAI:
            AIBookPickerView()
        }
    }

    private var bookCountText: String {
        "\(books.count) \(books.count == 1 ? "book" : "books")"
    }

    private static var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

/// 设置行：色调图标 + 标题 + 一句说明。chevron 由 `NavigationLink` 自带。
private struct SettingsRow: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: icon)
                .tIcon(.subheadline, weight: .semibold)
                .foregroundStyle(Theme.accent)
                .frame(width: Spacing.lg, height: Spacing.lg)
                .background(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(Theme.accentSoft)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.halfStep) {
                Text(title)
                    .tText(.body)
                Text(subtitle)
                    .tText(.meta)
            }
        }
        .padding(.vertical, Spacing.halfStep)
    }
}
