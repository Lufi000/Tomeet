import SwiftUI
import SwiftData

/// 生长页：累计高度（只按读完书的厚度）→ 下一个目标 → 动物墙 → 阅读尺子。
///
/// 高度与尺子同源：`ReadingMetrics.heightCM` 是唯一换算入口，
/// `GrowthEngine.snapshot` 是纯函数，重复求值不会重复解锁。
struct GrowthView: View {
    /// 打开一本书（设置里由 RootView 收起 sheet 后再打开）。
    var onOpenBook: ((Book) -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 动物格的列宽随 Dynamic Type 放大，AX 字号下自然降为单列。
    @ScaledMetric(relativeTo: .body) private var cellMinWidth: CGFloat = Spacing.hero

    @State private var snapshot: GrowthSnapshot?
    @State private var newlyUnlocked: [Animal] = []
    @State private var showsUnlock = false
    @State private var loadFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if loadFailed {
                    unavailable
                } else if let snapshot {
                    if showsUnlock, !newlyUnlocked.isEmpty {
                        unlockBanner
                            .padding(.horizontal, Spacing.md)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .scale(scale: 0.92).combined(with: .opacity)
                            )
                    }
                    header(snapshot)
                    if let goal = snapshot.nextGoal {
                        nextGoalCard(goal)
                    }
                    animalWall(snapshot)
                    rulerLink
                } else {
                    ProgressView()
                        .tint(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing.hero)
                        .accessibilityLabel("Loading your growth")
                }
            }
            .padding(.vertical, Spacing.sm)
        }
        .background(Theme.groupedCanvas)
        .navigationTitle("Growth")
        .animation(reduceMotion ? nil : .spring(duration: 0.45), value: showsUnlock)
        .sensoryFeedback(.success, trigger: newlyUnlocked.count)
        .task { load() }
    }

    // MARK: - Hero

    private func header(_ snapshot: GrowthSnapshot) -> some View {
        let total = snapshot.totals
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Total Height")
                .tText(.meta)

            heightValue(total.heightCM)
                .accessibilityLabel(
                    "Total height \(ReadingMetrics.centimetersText(total.heightCM)) centimeters"
                )

            (Text("\(total.finishedBooks) books finished")
                + Text(verbatim: " · ")
                + Text("\(total.reflections) reflections"))
                .tText(.meta)

            if total.finishedBooks == 0 {
                Text("Finish your first book and the ant moves in.")
                    .tText(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard(radius: Radius.lg)
        .padding(.horizontal, Spacing.md)
    }

    /// AX 字号下先尝试横排；放不下时数字与单位换两行，绝不缩小字号。
    private func heightValue(_ cm: Double) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(ReadingMetrics.centimetersText(cm))
                    .tText(.pageTitle)
                    .monospacedDigit()
                Text("cm")
                    .tText(.secondary)
            }

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(ReadingMetrics.centimetersText(cm))
                    .tText(.pageTitle)
                    .monospacedDigit()
                Text("cm")
                    .tText(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
    }

    private func nextGoalCard(_ goal: NextGoal) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Next Goal")
                .tText(.meta)

            HStack(spacing: Spacing.sm) {
                Image(systemName: goal.animal.symbolName)
                    .tIcon(IconRole.emphasis)
                    .foregroundStyle(Theme.ink)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(goal.animal.name)
                        .tText(.cellTitle)
                    Text(goal.animal.rule.goalText)
                        .tText(.secondary)
                }
            }

            ProgressView(value: goal.progress)
                .tint(Theme.accent)
                .accessibilityLabel("\(goal.animal.name) unlock progress")
                .accessibilityValue("\(Int((goal.progress * 100).rounded())) percent")

            Text(goal.remainingText)
                .tText(.meta)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tCard(radius: Radius.lg)
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Animals

    private func animalWall(_ snapshot: GrowthSnapshot) -> some View {
        let unlockedIDs = Set(snapshot.unlocked.map(\.animal.id))
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Animals")
                .tText(.sectionTitle)

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: cellMinWidth), spacing: Spacing.sm, alignment: .top),
                ],
                alignment: .leading,
                spacing: Spacing.lg
            ) {
                ForEach(AnimalCatalog.all) { animal in
                    animalCell(animal, unlocked: unlockedIDs.contains(animal.id))
                }
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private func animalCell(_ animal: Animal, unlocked: Bool) -> some View {
        VStack(spacing: Spacing.xs) {
            Image(systemName: animal.symbolName)
                .tIcon(IconRole.emphasis)
                .foregroundStyle(unlocked ? Theme.ink : Theme.inkSecondary)
                .frame(minWidth: Spacing.xl, minHeight: Spacing.xl)

            Text(animal.name)
                .tText(.body)

            Text(unlocked ? String(localized: "Unlocked") : animal.rule.goalText)
                .tText(.meta)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            unlocked
                ? String(localized: "\(animal.name), unlocked")
                : String(localized: "\(animal.name), locked, \(animal.rule.goalText)")
        )
    }

    private var rulerLink: some View {
        NavigationLink {
            ReadingRulerView(onOpenBook: onOpenBook)
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "books.vertical")
                    .tIcon(IconRole.control)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("The Long Shelf")
                        .tText(.cellTitle)
                    Text("Every finished book as a spine, to scale.")
                        .tText(.meta)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .tIcon(IconRole.badge)
                    .foregroundStyle(Theme.inkSecondary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.md)
            .tCard()
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Unlock

    private var unlockBanner: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: "sparkles")
                .tIcon(IconRole.emphasis)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(unlockTitle)
                    .tText(.cellTitle)
                Text("A new animal joined your shelf.")
                    .tText(.secondary)
            }

            Spacer()

            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    showsUnlock = false
                }
            } label: {
                Image(systemName: "xmark")
                    .tIcon(IconRole.badge)
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(
                        width: ReadingStats.minimumHitTarget,
                        height: ReadingStats.minimumHitTarget
                    )
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Dismiss unlock")
        }
        .padding(.leading, Spacing.md)
        .padding(.vertical, Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(Theme.accentSoft)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(unlockTitle). A new animal joined your shelf.")
    }

    private var unlockTitle: String {
        let names = newlyUnlocked.map(\.name)
        return String(localized: "\(names.joined(separator: ", ")) unlocked")
    }

    // MARK: - Error

    private var unavailable: some View {
        VStack(spacing: Spacing.sm) {
            Text("Growth couldn't be loaded.")
                .tText(.body)
            Text("Try again in a moment.")
                .tText(.secondary)
            TButton("Try Again", style: .secondary) {
                loadFailed = false
                load()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Spacing.md)
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Data

    private func load() {
        do {
            let growth = GrowthRepository(context: context)
            snapshot = try growth.evaluate(now: .now)

            let pending = try growth.drainNewlyUnlockedAnimals(now: .now)
            if !pending.isEmpty {
                newlyUnlocked = pending
                withAnimation(reduceMotion ? nil : .spring(duration: 0.45)) {
                    showsUnlock = true
                }
            }
        } catch {
            loadFailed = true
        }
    }
}
