#if DEBUG
import Foundation
import SwiftUI

/// 仅供截图验证：把小组件内容按 systemMedium 尺寸渲染到 App 里，方便用 simctl 截图。
/// 参数：`--ui-snapshot-widget=chinese|chinese-shuffled|english|empty|placeholder`
enum WidgetSnapshotSupport {
    private static let prefix = "--ui-snapshot-widget="

    static var isRequested: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains { $0.hasPrefix(prefix) || $0 == "--ui-snapshot-widget" }
    }

    static var mode: String {
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix(prefix) }) else {
            return "chinese"
        }
        return String(arg.dropFirst(prefix.count))
    }

    static var isShuffled: Bool { mode == "chinese-shuffled" }
    static var isEmpty: Bool { mode == "empty" }
    static var isPlaceholder: Bool { mode == "placeholder" }

    @MainActor
    static func prepare(defaults: UserDefaults = WidgetNoteSharedStore.sharedDefaults) -> WidgetNote? {
        if mode == "empty" {
            WidgetNoteSharedStore.saveNotes([], to: defaults)
            WidgetNoteSharedStore.clearSelection(in: defaults)
            return nil
        }

        let fixtures: [WidgetNote]
        if mode == "english" {
            fixtures = englishFixtures()
        } else {
            fixtures = chineseFixtures()
        }

        let now = Date()
        WidgetNoteSharedStore.saveNotes(fixtures, to: defaults)
        if let first = fixtures.first {
            WidgetNoteSharedStore.saveSelectedID(first.id, to: defaults)
            WidgetNoteSharedStore.saveNextRefreshAt(now.addingTimeInterval(WidgetNoteSharedStore.refreshInterval), to: defaults)
        }

        if isShuffled {
            _ = WidgetNoteSharedStore.shuffle(now: now, defaults: defaults)
        }
        return WidgetNoteSharedStore.resolveNote(now: now, defaults: defaults)
    }

    static func chineseFixtures() -> [WidgetNote] {
        [
            WidgetNote(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                text: "人是为了活着本身而活着，而不是为了活着之外的任何事物所活着。读到福贵牵着老牛走过田埂的那一刻，忽然明白平静也是一种力气。",
                bookTitle: "活着",
                kind: .reflection,
                color: nil,
                date: Date(timeIntervalSince1970: 1_765_000_000)
            ),
            WidgetNote(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
                text: "真正重要的东西，用眼睛是看不见的。",
                bookTitle: "小王子",
                kind: .highlight,
                color: .yellow,
                date: Date(timeIntervalSince1970: 1_764_900_000)
            ),
        ]
    }

    static func englishFixtures() -> [WidgetNote] {
        [
            WidgetNote(
                id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                text: "Opening irony: marriage is framed as a market transaction, not a romance, and every line of wit keeps that economic edge in view.",
                bookTitle: "Pride and Prejudice",
                kind: .highlight,
                color: .blue,
                date: Date(timeIntervalSince1970: 1_765_000_000)
            ),
            WidgetNote(
                id: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!,
                text: "A quieter novel than I expected; its real tension is between social convention and the courage to feel.",
                bookTitle: "A Room with a View",
                kind: .reflection,
                color: nil,
                date: Date(timeIntervalSince1970: 1_764_900_000)
            ),
        ]
    }
}

struct WidgetSnapshotHost: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var note: WidgetNote?

    var body: some View {
        ZStack {
            backdrop.ignoresSafeArea()

            Group {
                if WidgetSnapshotSupport.isPlaceholder {
                    RandomNotePlaceholderView()
                } else if WidgetSnapshotSupport.isEmpty || note == nil {
                    RandomNoteEmptyView()
                } else if let note {
                    RandomNoteCardView(note: note) {
                        RandomNoteShuffleLabel()
                    }
                }
            }
            .frame(width: 358, height: 170)
            .background(RandomNoteWidgetBackground())
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .task {
            guard !WidgetSnapshotSupport.isPlaceholder else { return }
            note = WidgetSnapshotSupport.prepare()
        }
    }

    private var backdrop: Color {
        colorScheme == .dark
            ? Color(red: 0.07, green: 0.07, blue: 0.07)
            : Color(red: 0.85, green: 0.83, blue: 0.79)
    }
}
#endif
