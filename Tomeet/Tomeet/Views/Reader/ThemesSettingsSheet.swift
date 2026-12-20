import SwiftData
import SwiftUI

/// 主题与设置面板：原生 Form 分组 —— 文字大小、行距、主题网格、自动夜间、边距与缩进。
/// 不含亮度：亮度归系统管（控制中心 / 自动亮度），见 `ScreenBrightnessGuardTests`。
struct ThemesSettingsSheet: View {
    let settings: ReaderSettings
    /// 主题（或自动夜间）变了立刻通知阅读器重上色，面板后面能实时预览。
    var onThemeChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @State private var showAdvanced = false

    /// 控件尺寸常量（测试共用）。
    enum ControlMetrics {
        /// 字号 +/− 按钮的命中区：HIG 44pt 下限。
        static let tapTarget = ReadingStats.minimumHitTarget
    }

    private var isDarkAppearance: Bool { colorScheme == .dark }

    var body: some View {
        NavigationStack {
            Form {
                Section("Text") {
                    fontSizeRow
                    lineSpacingRow
                }

                Section("Theme") {
                    themeGrid
                }

                Section {
                    Toggle("Follow System Appearance", isOn: autoNightBinding)
                } footer: {
                    Text("Uses your light and dark theme choices as the system appearance changes.")
                        .tText(.hint)
                }

                Section {
                    DisclosureGroup("Margins & Indent", isExpanded: $showAdvanced) {
                        advancedSection
                    }
                }
            }
            .navigationTitle("Themes & Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear {
            try? modelContext.save()
        }
    }

    // MARK: - 文字大小 + 行距

    private var fontSizeRow: some View {
        HStack(spacing: Spacing.sm) {
            Text("Text Size")
                .tText(.body)
            Spacer(minLength: Spacing.sm)
            HStack(spacing: Spacing.xs) {
                fontButton(
                    systemName: "minus",
                    label: "Decrease text size",
                    enabled: settings.canDecreaseFontSize,
                    delta: -ReaderSettings.fontSizeStep
                )
                Text("\(Int(settings.fontSize)) pt")
                    .tText(.meta)
                    .monospacedDigit()
                    .frame(minWidth: Spacing.xl)
                    .multilineTextAlignment(.center)
                    .accessibilityLabel("Text size \(Int(settings.fontSize)) points")
                fontButton(
                    systemName: "plus",
                    label: "Increase text size",
                    enabled: settings.canIncreaseFontSize,
                    delta: ReaderSettings.fontSizeStep
                )
            }
        }
    }

    private func fontButton(
        systemName: String,
        label: LocalizedStringKey,
        enabled: Bool,
        delta: Double
    ) -> some View {
        Button {
            settings.adjustFontSize(by: delta)
            save()
        } label: {
            Image(systemName: systemName)
                .tIcon(.subheadline, weight: .semibold)
                .foregroundStyle(enabled ? Theme.ink : Theme.inkTertiary)
                .frame(width: ControlMetrics.tapTarget, height: ControlMetrics.tapTarget)
                .background(Circle().fill(Theme.fill))
        }
        .buttonStyle(.pressable)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private var lineSpacingRow: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Line Spacing")
                .tText(.body)
            Picker("Line Spacing", selection: spacingBinding) {
                ForEach(SpacingPreset.allCases) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var spacingBinding: Binding<SpacingPreset> {
        Binding(
            get: { settings.spacingPreset },
            set: { settings.apply($0); save() }
        )
    }

    private var autoNightBinding: Binding<Bool> {
        Binding(
            get: { settings.autoNightTheme },
            set: {
                settings.autoNightTheme = $0
                save()
                onThemeChange()
            }
        )
    }

    // MARK: - 主题网格

    private var themeGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
            spacing: Spacing.sm
        ) {
            ForEach(ReaderTheme.allCases) { theme in
                themeCard(theme)
            }
        }
        .padding(.vertical, Spacing.halfStep)
    }

    private func themeCard(_ theme: ReaderTheme) -> some View {
        let isSelected = settings.selectedTheme(isDarkAppearance: isDarkAppearance) == theme
        return Button {
            settings.setTheme(theme, isDarkAppearance: isDarkAppearance)
            save()
            onThemeChange()
        } label: {
            VStack(spacing: Spacing.xs) {
                Text("Aa")
                    .tText(.sectionTitle, color: theme.textColor)
                Text(theme.displayName)
                    .tText(.hint, color: theme.textColor.opacity(0.8))
            }
            .frame(maxWidth: .infinity, minHeight: Spacing.hero + Spacing.xs)
            .background(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(theme.backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(
                        isSelected ? Theme.accent : Theme.separator,
                        lineWidth: isSelected ? 3 : 0.5
                    )
            )
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .tIcon(IconRole.badge)
                        .foregroundStyle(Theme.onAccent, Theme.accentFill)
                        .padding(Spacing.xs)
                }
            }
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(theme.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 边距与缩进

    private var advancedSection: some View {
        VStack(spacing: Spacing.md) {
            stepperRow(
                title: "First-Line Indent",
                icon: "text.alignleft",
                value: Binding(
                    get: { settings.firstLineIndent },
                    set: { settings.firstLineIndent = $0; save() }
                ),
                step: 0.5,
                range: 0...4
            )
            sliderRow(
                title: "Horizontal Margin",
                icon: "arrow.left.and.right.square",
                value: Binding(
                    get: { settings.horizontalMargin },
                    set: { settings.horizontalMargin = $0; save() }
                ),
                range: 12...64,
                step: 2
            )
            sliderRow(
                title: "Vertical Margin",
                icon: "arrow.up.and.down.square",
                value: Binding(
                    get: { settings.verticalMargin },
                    set: { settings.verticalMargin = $0; save() }
                ),
                range: 12...80,
                step: 2
            )
        }
        .padding(.vertical, Spacing.xs)
    }

    private func sliderRow(
        title: LocalizedStringKey,
        icon: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: icon)
                    .tIcon(IconRole.badge)
                    .foregroundStyle(Theme.inkSecondary)
                Text(title)
                    .tText(.secondary)
                Spacer()
                Text(String(format: "%.0f", value.wrappedValue))
                    .tText(.meta)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .tint(Theme.accent)
        }
    }

    private func stepperRow(
        title: LocalizedStringKey,
        icon: String,
        value: Binding<Double>,
        step: Double,
        range: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: icon)
                .tIcon(IconRole.badge)
                .foregroundStyle(Theme.inkSecondary)
            Text(title)
                .tText(.secondary)
            Spacer()
            Stepper(
                value: Binding(
                    get: { value.wrappedValue },
                    set: { newValue in
                        value.wrappedValue = min(max(newValue, range.lowerBound), range.upperBound)
                        save()
                    }
                ),
                in: range,
                step: step
            ) {
                Text(String(format: String(localized: "%.1f em"), value.wrappedValue))
                    .tText(.meta)
                    .monospacedDigit()
            }
        }
    }

    private func save() {
        try? modelContext.save()
    }
}
