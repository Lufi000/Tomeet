import Foundation

enum WidgetNoteSelector {
    /// 随机池只纳入有书写文本的笔记；空白文本一律留在池外。
    static func eligible(_ notes: [WidgetNote]) -> [WidgetNote] {
        notes.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// 从池中随机取一条；池大于 1 时避开 `excludedID`，避免「换一条」连续出现同一条。
    static func pick<G: RandomNumberGenerator>(
        from notes: [WidgetNote],
        excluding excludedID: UUID?,
        using rng: inout G
    ) -> WidgetNote? {
        let pool = eligible(notes)
        guard !pool.isEmpty else { return nil }

        let candidates: [WidgetNote]
        if pool.count > 1, let excludedID {
            let remaining = pool.filter { $0.id != excludedID }
            candidates = remaining.isEmpty ? pool : remaining
        } else {
            candidates = pool
        }

        let index = Int.random(in: 0..<candidates.count, using: &rng)
        return candidates[index]
    }
}
