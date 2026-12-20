import SwiftUI
import SwiftData

/// 阅读统计：今天 / 本周 / 本月、读完 / 在读 / 藏书、连续天数、评分分布。
/// 入口在 Settings，数据来自 `ReadingRepository`。
struct ReadingStatsView: View {
    @Environment(\.modelContext) private var context
    @ScaledMetric(relativeTo: .body) private var tileMinWidth: CGFloat = Spacing.xxl * 2

    @State private var statistics = ReadingStatistics.empty
    @State private var reflections: [ReflectionEntry] = []
    @State private var loadFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if loadFailed {
                    unavailable
                } else {
                    statisticsGrid
                    streakRow
                    ratingSpread
                }
            }
            .padding(.vertical, Spacing.sm)
        }
        .background(Theme.groupedCanvas)
        .navigationTitle("Reading Stats")
        .task { load() }
    }

    // MARK: - Statistics

    private var statisticsGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: tileMinWidth), spacing: Spacing.sm)],
            alignment: .leading,
            spacing: Spacing.sm
        ) {
            StatTile(
                value: durationText(statistics.todaySeconds),
                label: String(localized: "Today"),
                spokenValue: String(localized: "\(statistics.todaySeconds / 60) minutes read today")
            )
            StatTile(
                value: durationText(weeklySeconds),
                label: String(localized: "This Week"),
                spokenValue: String(localized: "\(weeklySeconds / 60) minutes read this week")
            )
            StatTile(
                value: durationText(monthlySeconds),
                label: String(localized: "This Month"),
                spokenValue: String(localized: "\(monthlySeconds / 60) minutes read this month")
            )
            StatTile(
                value: "\(statistics.booksFinished)",
                label: String(localized: "Finished"),
                spokenValue: String(localized: "\(statistics.booksFinished) books finished")
            )
            StatTile(
                value: "\(booksInProgress)",
                label: String(localized: "Reading"),
                spokenValue: String(localized: "\(booksInProgress) books in progress")
            )
            StatTile(
                value: "\(booksToRead)",
                label: String(localized: "Want to Read"),
                spokenValue: String(localized: "\(booksToRead) books still to read")
            )
        }
        .padding(.horizontal, Spacing.md)
    }

    private var streakRow: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "flame.fill")
                .tIcon(IconRole.badge)
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("\(statistics.streakDays) day streak")
                .tText(.meta)
        }
        .padding(.horizontal, Spacing.md)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(statistics.streakDays) day streak")
    }

    private var weeklySeconds: Int {
        guard let interval = Calendar.current.dateInterval(of: .weekOfYear, for: .now) else { return 0 }
        return statistics.seconds(from: interval.start, to: interval.end)
    }

    private var monthlySeconds: Int {
        guard let interval = Calendar.current.dateInterval(of: .month, for: .now) else { return 0 }
        return statistics.seconds(from: interval.start, to: interval.end)
    }

    private var booksInProgress: Int {
        max(statistics.booksStarted - statistics.booksFinished, 0)
    }

    private var booksToRead: Int {
        max(statistics.booksInLibrary - statistics.booksStarted, 0)
    }

    private var completionText: String {
        guard statistics.booksStarted > 0 else { return String(localized: "No books started yet.") }
        let percent = Int((Double(statistics.booksFinished) / Double(statistics.booksStarted) * 100).rounded())
        return String(localized: "\(percent)% of started books finished.")
    }

    // MARK: - Ratings

    private var ratingSpread: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ratings")
                    .tText(.sectionTitle)
                Spacer()
                Text(completionText)
                    .tText(.meta)
            }
            HStack(spacing: Spacing.md) {
                ForEach([5, 4, 3, 2, 1], id: \.self) { star in
                    VStack(spacing: Spacing.halfStep) {
                        Text("\(ratingCounts[star] ?? 0)")
                            .tText(.cellTitle)
                            .monospacedDigit()
                        HStack(spacing: Spacing.halfStep) {
                            Image(systemName: "star.fill").tIcon(IconRole.badge)
                            Text("\(star)").tText(.meta)
                        }
                        .foregroundStyle(Theme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        Text("\(ratingCounts[star] ?? 0) books")
                            + Text(verbatim: ", ")
                            + Text("Rated \(star) out of 5")
                    )
                }
            }
            .padding(Spacing.sm)
            .tCard()
        }
        .padding(.horizontal, Spacing.md)
    }

    private var ratingCounts: [Int: Int] {
        Dictionary(grouping: reflections.compactMap(\.rating), by: { $0 })
            .mapValues(\.count)
    }

    private func durationText(_ seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes < 60 { return String(localized: "\(minutes)m") }
        return String(localized: "\(minutes / 60)h \(minutes % 60)m")
    }

    // MARK: - Error

    private var unavailable: some View {
        VStack(spacing: Spacing.sm) {
            Text("Reading stats couldn't be loaded.")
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

    private func load() {
        do {
            let repository = ReadingRepository(context: context)
            statistics = try repository.statistics(now: .now)
            reflections = try repository.reflections(limit: nil)
        } catch {
            loadFailed = true
        }
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let spokenValue: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(value)
                .tText(.sectionTitle)
                .monospacedDigit()
            Text(label)
                .tText(.meta)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.sm)
        .tCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenValue)
    }
}
