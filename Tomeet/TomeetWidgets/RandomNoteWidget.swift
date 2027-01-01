import AppIntents
import SwiftUI
import WidgetKit

struct RandomNoteEntry: TimelineEntry {
    let date: Date
    let note: WidgetNote?
    let isPlaceholder: Bool
}

struct RandomNoteProvider: TimelineProvider {
    func placeholder(in context: Context) -> RandomNoteEntry {
        RandomNoteEntry(date: .now, note: nil, isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (RandomNoteEntry) -> Void) {
        let note = WidgetNoteSharedStore.resolveNote()
        completion(RandomNoteEntry(date: .now, note: note, isPlaceholder: false))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RandomNoteEntry>) -> Void) {
        let now = Date()
        let note = WidgetNoteSharedStore.resolveNote(now: now)
        let entry = RandomNoteEntry(date: now, note: note, isPlaceholder: false)
        let refreshDate = WidgetNoteSharedStore.nextRefreshDate(now: now)
        completion(Timeline(entries: [entry], policy: .after(refreshDate)))
    }
}

struct RandomNoteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: TomeetWidgetKind.randomNote, provider: RandomNoteProvider()) { entry in
            RandomNoteWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Random Note")
        .description("See a random note from your reading.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct RandomNoteWidgetEntryView: View {
    let entry: RandomNoteEntry

    var body: some View {
        Group {
            if entry.isPlaceholder {
                RandomNotePlaceholderView()
            } else if let note = entry.note {
                RandomNoteCardView(note: note) {
                    Button(intent: ShuffleNoteIntent()) {
                        RandomNoteShuffleLabel()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Another Note")
                }
                .widgetURL(WidgetNoteDeepLink.url(for: note))
            } else {
                RandomNoteEmptyView()
            }
        }
        .containerBackground(for: .widget) {
            RandomNoteWidgetBackground()
        }
    }
}
