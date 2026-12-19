import SwiftUI
import SwiftData

/// 生长页：累计时长 → 动物 → 成就。所有数值来自 ReadingMetrics / GrowthProfile，
/// 与 Ruler、Journal 共享同一份计算，避免两个页面讲出两个故事。
struct GrowthView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var profile: GrowthProfile?
    @State private var achievements: [Achievement] = []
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

                    if let profile {
                        hero(profile)
                        animalGrid(profile)
                        rulerLink
                        achievementsSection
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

    private func hero(_ profile: GrowthProfile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .center, spacing: Spacing.md) {
                Image(systemName: profile.current.symbolName)
                    .tIcon(IconRole.display)
                    .foregroundStyle(Theme.accent)
                    .frame(
                        width: ReadingMetrics.minimumHitTarget,
                        height: ReadingMetrics.minimumHitTarget
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(profile.current.displayName)
                        .tText(.pageTitle)
                    Text(profile.current.summary)
                        .tText(.secondary)
                }
            }

            HStack(spacing: Spacing.xs) {
                Text(durationText(profile.statistics.totalSeconds))
                    .tText(.body)
                Text("read in total")
                    .tText(.meta)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(profile.totalMinutes) minutes read in total")

            if let next = profile.next {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack {
                        Text("Next: \(next.displayName)")
                            .tText(.meta)
                        Spacer()
                        Text("\(next.requiredMinutes / 60)h")
                            .tText(.meta)
                    }
                    ProgressView(value: profile.progressToNext)
                        .tint(Theme.accent)
                        .accessibilityLabel("Progress to \(next.displayName)")
                        .accessibilityValue("\(Int(profile.progressToNext * 100)) percent")
                }
            } else {
                Text("Every animal is on your shelf. Keep reading.")
                    .tText(.meta)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .padding(.horizontal, Spacing.md)
    }

    private func durationText(_ seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    // MARK: - Animals

    private func animalGrid(_ profile: GrowthProfile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Animals")
                .tText(.sectionTitle)

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Spacing.sm),
                    GridItem(.flexible(), spacing: Spacing.sm),
                    GridItem(.flexible(), spacing: Spacing.sm),
                ],
                spacing: Spacing.sm
            ) {
                ForEach(Animal.allCases) { animal in
                    AnimalCard(
                        animal: animal,
                        isCurrent: animal == profile.current,
                        isUnlocked: profile.totalMinutes >= animal.requiredMinutes
                    )
                }
            }
        }
        .padding(.horizontal, Spacing.md)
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
                    Text("See every book's reading time as a spine.")
                        .tText(.meta)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .tIcon(IconRole.badge)
                    .foregroundStyle(Theme.inkTertiary)
            }
            .padding(Spacing.md)
            .tCard()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.md)
    }

    // MARK: - Achievements

    private var achievementsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Milestones")
                .tText(.sectionTitle)

            ForEach(achievements) { achievement in
                HStack(spacing: Spacing.sm) {
                    Image(systemName: achievement.symbolName)
                        .tIcon(IconRole.control)
                        .foregroundStyle(achievement.isUnlocked ? Theme.accent : Theme.inkFaint)
                        .frame(
                            width: ReadingMetrics.minimumHitTarget,
                            height: ReadingMetrics.minimumHitTarget
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(achievement.title)
                            .tText(.cellTitle, color: achievement.isUnlocked ? nil : Theme.inkTertiary)
                        Text(achievement.detail)
                            .tText(.meta)
                    }

                    Spacer()

                    Image(systemName: achievement.isUnlocked ? "checkmark.circle.fill" : "lock")
                        .tIcon(IconRole.badge)
                        .foregroundStyle(achievement.isUnlocked ? Theme.accent : Theme.inkFaint)
                        .accessibilityHidden(true)
                }
                .padding(Spacing.sm)
                .tCard()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(achievement.title), \(achievement.detail), \(achievement.isUnlocked ? "unlocked" : "locked")"
                )
            }
        }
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
                        width: ReadingMetrics.minimumHitTarget,
                        height: ReadingMetrics.minimumHitTarget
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
        let names = newlyUnlocked.map(\.displayName)
        if names.count == 1 { return "\(names[0]) unlocked" }
        return "\(names.joined(separator: ", ")) unlocked"
    }

    // MARK: - Data

    private func load() {
        do {
            let reading = ReadingRepository(context: context)
            let stats = try reading.statistics(now: .now)
            achievements = AchievementCatalog.all(statistics: stats)

            let growth = GrowthRepository(context: context)
            profile = try growth.evaluate(now: .now)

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

private struct AnimalCard: View {
    let animal: Animal
    let isCurrent: Bool
    let isUnlocked: Bool

    var body: some View {
        VStack(spacing: Spacing.xs) {
            Image(systemName: animal.symbolName)
                .tIcon(IconRole.emphasis)
                .foregroundStyle(isUnlocked ? Theme.accent : Theme.inkFaint)
                .overlay(alignment: .bottomTrailing) {
                    if !isUnlocked {
                        Image(systemName: "lock.fill")
                            .tIcon(IconRole.badge)
                            .foregroundStyle(Theme.inkTertiary)
                    }
                }

            Text(animal.displayName)
                .tText(.cellTitle, color: isUnlocked ? nil : Theme.inkTertiary)
                .lineLimit(1)

            Text(isUnlocked ? (isCurrent ? "Now" : "Unlocked") : requirementText)
                .tText(.meta)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.sm)
        .tCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var requirementText: String {
        let hours = animal.requiredMinutes / 60
        return hours > 0 ? "\(hours)h" : "Locked"
    }

    private var accessibilityText: String {
        if isUnlocked {
            return isCurrent
                ? "\(animal.displayName), current animal"
                : "\(animal.displayName), unlocked"
        }
        return "\(animal.displayName), locked until \(animal.requiredMinutes / 60) hours of reading"
    }
}