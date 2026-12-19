import SwiftUI
import SwiftData

/// 路径页：按方向列出策划好的阅读序列，卡片直接进入路径详情。
struct PathView: View {
    @Environment(\.modelContext) private var context

    @State private var directions: [DirectionDefinition] = []
    @State private var enrollments: [String: PathEnrollment] = [:]
    @State private var loadFailed = false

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
                        ForEach(directions) { direction in
                            directionSection(direction)
                        }
                    }
                }
                .padding(.vertical, Spacing.sm)
            }
            .background(Theme.canvas)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .task { load() }
        }
    }

    // MARK: - 内容

    private var trialBadge: some View {
        Label("Free trial · every path unlocked", systemImage: "gift")
            .tText(.meta)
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
        guard enrollment.completedBookKeys.count < path.books.count else {
            return "Completed"
        }
        let schedule = PathSchedule(bookCount: path.books.count, joinedAt: enrollment.joinedAt)
        return "Week \(schedule.currentWeek(now: .now)) of \(path.books.count)"
    }

    // MARK: - 数据

    private func load() {
        do {
            directions = try PathCatalogLoader.load().directions
        } catch {
            loadFailed = true
            return
        }

        let repository = PathRepository(context: context)
        var loaded: [String: PathEnrollment] = [:]
        for path in directions.flatMap(\.paths) {
            loaded[path.id] = try? repository.enrollment(pathID: path.id)
        }
        enrollments = loaded
    }
}