import AppIntents
import WidgetKit

struct ShuffleNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Shuffle Note"
    static var description = IntentDescription("Show a different note on the Tomeet widget.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        WidgetNoteSharedStore.shuffle()
        WidgetCenter.shared.reloadTimelines(ofKind: TomeetWidgetKind.randomNote)
        return .result()
    }
}
