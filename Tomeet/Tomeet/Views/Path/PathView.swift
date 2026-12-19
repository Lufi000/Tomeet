import SwiftUI
import SwiftData

/// 路径页：按方向列出策划好的阅读序列，卡片直接进入路径详情。
struct PathView: View {
    @Query private var enrollmentRows: [PathEnrollment]

    @State private var directions: [DirectionDefinition] = []
    @State private var loadFailed = false

    /// 按 `pathID` 建索引；循环写入，重复键不会像 `uniqueKeysWithValues:` 那样崩。
    private var enrollments: [String: PathEnrollment] {
        var lookup: [String: PathEnrollment] = [:]
        for enrollment in enrollmentRows {
            lookup[enrollment.pathID] = enrollment
        }
        return lookup
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    TPageHeader("Paths", subtitle: "Read a sequence, not a pile.")

                    trialBadge
                        .padding(.horizontal, Spacing.md)

                    if loadFailed {
                        TEmptyState(
                            illustration: "EmptyStateReading",
                            title: "Paths are unavailable",
                            message: "Update the app and try again."
                        )
                    } else {
                        ForEach(directions.filter { !$0.paths.isEmpty }) { direction in
                            directionSection(direction)
                        }
                    }
                }
                .padding(.vertical, Spacing.sm)

                NavigationLink("All notes") {
                    NotesView(path: nil)
                }
                .tText(.button)
                .padding(.horizontal, Spacing.md)
                .padding(.bottom, Spacing.xl)
            }
            .background(Theme.canvas)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .task { load() }
        }
    }

    // MARK: - 内容

    private var trialBadge: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "gift")
                .tIcon(IconRole.badge)
            Text("Free trial · every path unlocked")
                .tText(.meta)
        }
        .padding(Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tCard()
    }

    private func directionSection(_ direction: DirectionDefinition) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(direction.title)
                    .tText(.sectionTitle)
                Text(direction.subtitle)
                    .tText(.secondary)
            }

            ForEach(direction.paths) { path in
                NavigationLink {
                    PathDetailView(path: path, enrollment: enrollments[path.id])
                } label: {
                    pathCard(path)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Spacing.md)
    }

    private func pathCard(_ path: PathDefinition) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(path.title)
                .tText(.cellTitle)
            Text(path.promise)
                .tText(.secondary)
            Text("\(path.weeks) weeks · \(path.books.count) books")
                .tText(.meta)
            Text(statusText(for: path))
                .tText(.meta, color: Theme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.md)
        .tCard()
        .accessibilityElement(children: .combine)
    }

    private func statusText(for path: PathDefinition) -> String {
        guard let enrollment = enrollments[path.id] else {
            return "Not joined"
        }
        if !path.books.isEmpty,
           path.books.allSatisfy({ enrollment.completedBookKeys.contains($0.key) }) {
            return "Completed"
        }
        let schedule = PathSchedule(bookCount: path.books.count, joinedAt: enrollment.joinedAt)
        return "Week \(schedule.currentWeek(now: .now)) of \(path.weeks)"
    }

    // MARK: - 数据

    private func load() {
        do {
            directions = try PathCatalogLoader.load().directions
        } catch {
            loadFailed = true
        }
    }
}
