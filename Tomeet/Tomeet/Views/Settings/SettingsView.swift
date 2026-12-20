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
    @State private var language = AppLanguage.current
    @State private var showRestartAlert = false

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
                            title: String(localized: "Library"),
                            subtitle: bookCountText
                        )
                    }

                    NavigationLink(value: SettingsRoute.growth) {
                        SettingsRow(
                            icon: "leaf.fill",
                            title: String(localized: "Growth"),
                            subtitle: String(localized: "Reading height and animals")
                        )
                    }

                    NavigationLink(value: SettingsRoute.ruler) {
                        SettingsRow(
                            icon: "ruler.fill",
                            title: String(localized: "The Long Shelf"),
                            subtitle: String(localized: "Finished books as spines, to scale")
                        )
                    }

                    NavigationLink(value: SettingsRoute.stats) {
                        SettingsRow(
                            icon: "chart.bar.fill",
                            title: String(localized: "Reading Stats"),
                            subtitle: String(localized: "Time, streaks, and ratings")
                        )
                    }
                }

                Section("AI") {
                    NavigationLink(value: SettingsRoute.providers) {
                        SettingsRow(
                            icon: "sparkles",
                            title: String(localized: "AI Provider"),
                            subtitle: String(localized: "Built-in or your own endpoint")
                        )
                    }

                    NavigationLink(value: SettingsRoute.askAI) {
                        SettingsRow(
                            icon: "bubble.left.and.text.bubble.right.fill",
                            title: String(localized: "Ask About a Book"),
                            subtitle: String(localized: "Chat with the AI about what you're reading")
                        )
                    }
                }

                Section("Language") {
                    Picker("Language", selection: $language) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .onChange(of: language) { _, newValue in
                        guard newValue != AppLanguage.current else { return }
                        AppLanguage.select(newValue)
                        showRestartAlert = true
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
            .alert("Restart Required", isPresented: $showRestartAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The new language will take effect after you restart the app.")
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
        String(localized: "\(books.count) books")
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
