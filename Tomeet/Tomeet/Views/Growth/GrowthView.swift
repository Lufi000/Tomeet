import SwiftUI
import SwiftData

/// 生长页：累计高度（只按读完书的厚度）→ 下一个目标 → 动物墙 → 阅读尺子。
///
/// 高度与尺子同源：`ReadingMetrics.heightCM` 是唯一换算入口，
/// `GrowthEngine.snapshot` 是纯函数，重复求值不会重复解锁。
struct GrowthView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 动物格的列宽随 Dynamic Type 放大，AX 字号下自然降为单列，不截断条件文案。
    @ScaledMetric(relativeTo: .body) private var cellMinWidth: CGFloat = Spacing.hero

    @State private var snapshot: GrowthSnapshot?
    @State private var newlyUnlocked: [Animal] = []
    @State private var showsUnlock = false
    @State private var loadFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Growth")
                        .tText(.pageTitle)
                        .padding(.horizontal, Spacing.md)

                    if showsUnlock, !newlyUnlocked.isEmpty {
                        unlockBanner
                            .padding(.horizontal, Spacing.md)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .scale(scale: 0.92).combined(with: .opacity)
                            )
                    }

                    if let snapshot {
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
            .background(Theme.canvas)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .animation(reduceMotion ? nil : .spring(duration: 0.45), value: showsUnlock)
            .sensoryFeedback(.success, trigger: newlyUnlocked.count)
            .alert("Growth unavailable", isPresented: $loadFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your reading history couldn't be loaded. Try again in a moment.")
            }
            .task { load() }
        }
    }

    // MARK: - Hero

    private func header(_ snapshot: GrowthSnapshot) -> some View {
        let total = snapshot.totals
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Total height")
                .tText(.secondary, color: Theme.ink)

            heightValue(total.heightCM)
                .accessibilityLabel(
                    "Total height \(ReadingMetrics.centimetersText(total.heightCM)) centimeters"
                )

            Text("\(total.finishedBooks) books finished · \(total.reflections) reflections")
                .tText(.meta, color: Theme.ink)

            if total.finishedBooks == 0 {
                Text("Finish your first book and the ant moves in.")
                    .tText(.secondary, color: Theme.ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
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
                    .tText(.secondary, color: Theme.ink)
            }

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(ReadingMetrics.centimetersText(cm))
                    .tText(.pageTitle)
                    .monospacedDigit()
                Text("cm")
                    .tText(.secondary, color: Theme.ink)
            }
        }
        .accessibilityElement(children: .ignore)
    }

    private func nextGoalCard(_ goal: NextGoal) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Next goal")
                .tText(.meta, color: Theme.ink)

            HStack(spacing: Spacing.sm) {
                Image(systemName: goal.animal.symbolName)
                    .tIcon(IconRole.emphasis)
                    .foregroundStyle(Theme.ink)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(goal.animal.name)
                        .tText(.sectionTitle)
                    Text(goal.animal.rule.goalText)
                        .tText(.secondary, color: Theme.ink)
                }
            }

            ProgressView(value: goal.progress)
                .tint(Theme.accent)
                .accessibilityLabel("\(goal.animal.name) unlock progress")
                .accessibilityValue("\(Int((goal.progress * 100).rounded())) percent")

            Text(goal.remainingText)
                .tText(.meta, color: Theme.ink)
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
                .tText(.body, color: Theme.ink)

            Text(unlocked ? "Unlocked" : animal.rule.goalText)
                .tText(.meta, color: Theme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            unlocked
                ? "\(animal.name), unlocked"
                : "\(animal.name), locked, \(animal.rule.goalText)"
        )
    }

    private var rulerLink: some View {
        NavigationLink {
            ReadingRulerView()
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "books.vertical")
                    .tIcon(IconRole.control)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("The Long Shelf")
                        .tText(.cellTitle)
                    Text("Every finished book as a spine, to scale.")
                        .tText(.meta, color: Theme.ink)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .tIcon(IconRole.badge)
                    .foregroundStyle(Theme.inkSecondary)
            }
            .padding(Spacing.md)
            .tCard()
        }
        .buttonStyle(.plain)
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
                    .tText(.secondary, color: Theme.ink)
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
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss unlock")
        }
        .padding(.leading, Spacing.md)
        .padding(.vertical, Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(Theme.userBubble)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(unlockTitle). A new animal joined your shelf.")
    }

    private var unlockTitle: String {
        let names = newlyUnlocked.map(\.name)
        if names.count == 1 { return "\(names[0]) unlocked" }
        return "\(names.joined(separator: ", ")) unlocked"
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