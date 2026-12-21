import Foundation

/// App Group 共享存储：主 App 写镜像，Widget 只读镜像并写回当前选中项。
enum WidgetNoteSharedStore {
    nonisolated static let appGroupID = "group.com.ivy.Tomeet"
    static let notesKey = "tomeet.widget.randomNote.notes"
    static let selectedIDKey = "tomeet.widget.randomNote.selectedID"
    static let refreshAtKey = "tomeet.widget.randomNote.refreshAt"

    /// 系统 timeline 刷新时换一条的间隔；按钮换条后也从这一刻重新计时。
    static let refreshInterval: TimeInterval = 6 * 60 * 60

    nonisolated static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    // MARK: - 镜像读写

    static func loadNotes(from defaults: UserDefaults = sharedDefaults) -> [WidgetNote] {
        guard let data = defaults.data(forKey: notesKey) else { return [] }
        return (try? JSONDecoder().decode([WidgetNote].self, from: data)) ?? []
    }

    static func saveNotes(_ notes: [WidgetNote], to defaults: UserDefaults = sharedDefaults) {
        guard let data = try? JSONEncoder().encode(notes) else { return }
        defaults.set(data, forKey: notesKey)
    }

    static func loadSelectedID(from defaults: UserDefaults = sharedDefaults) -> UUID? {
        guard let raw = defaults.string(forKey: selectedIDKey) else { return nil }
        return UUID(uuidString: raw)
    }

    static func saveSelectedID(_ id: UUID?, to defaults: UserDefaults = sharedDefaults) {
        if let id {
            defaults.set(id.uuidString, forKey: selectedIDKey)
        } else {
            defaults.removeObject(forKey: selectedIDKey)
        }
    }

    static func loadNextRefreshAt(from defaults: UserDefaults = sharedDefaults) -> Date? {
        let timestamp = defaults.double(forKey: refreshAtKey)
        guard timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }

    static func saveNextRefreshAt(_ date: Date, to defaults: UserDefaults = sharedDefaults) {
        defaults.set(date.timeIntervalSince1970, forKey: refreshAtKey)
    }

    static func nextRefreshDate(now: Date = .now, defaults: UserDefaults = sharedDefaults) -> Date {
        if let stored = loadNextRefreshAt(from: defaults), stored > now {
            return stored
        }
        return now.addingTimeInterval(refreshInterval)
    }

    // MARK: - 当前条目

    /// Widget 加载 / timeline 刷新：
    /// - 持久化的当前条目仍有效且未到刷新时间 → 沿用，保证重建不跳变；
    /// - 首次加载、到期刷新、或当前条目已失效 → 随机（池 > 1 时避开当前），并写回共享存储。
    static func resolveNote(now: Date = .now, defaults: UserDefaults = sharedDefaults) -> WidgetNote? {
        var rng = SystemRandomNumberGenerator()
        return resolveNote(now: now, defaults: defaults, using: &rng)
    }

    static func resolveNote<G: RandomNumberGenerator>(
        now: Date = .now,
        defaults: UserDefaults = sharedDefaults,
        using rng: inout G
    ) -> WidgetNote? {
        let pool = WidgetNoteSelector.eligible(loadNotes(from: defaults))
        guard !pool.isEmpty else {
            clearSelection(in: defaults)
            return nil
        }

        let currentID = loadSelectedID(from: defaults)
        let current = currentID.flatMap { id in pool.first { $0.id == id } }
        if let current,
           let refreshAt = loadNextRefreshAt(from: defaults),
           now < refreshAt {
            return current
        }

        let next = WidgetNoteSelector.pick(from: pool, excluding: current?.id, using: &rng)
        saveSelectedID(next?.id, to: defaults)
        saveNextRefreshAt(now.addingTimeInterval(refreshInterval), to: defaults)
        return next
    }

    /// 点「换一条」：换到与当前不同的一条并写回共享存储，由 Widget reload 后直接显示。
    @discardableResult
    static func shuffle(now: Date = .now, defaults: UserDefaults = sharedDefaults) -> WidgetNote? {
        var rng = SystemRandomNumberGenerator()
        return shuffle(now: now, defaults: defaults, using: &rng)
    }

    @discardableResult
    static func shuffle<G: RandomNumberGenerator>(
        now: Date = .now,
        defaults: UserDefaults = sharedDefaults,
        using rng: inout G
    ) -> WidgetNote? {
        let pool = WidgetNoteSelector.eligible(loadNotes(from: defaults))
        guard !pool.isEmpty else {
            clearSelection(in: defaults)
            return nil
        }

        let currentID = loadSelectedID(from: defaults)
        let current = currentID.flatMap { id in pool.first { $0.id == id } }
        let next = WidgetNoteSelector.pick(from: pool, excluding: current?.id, using: &rng)
        saveSelectedID(next?.id, to: defaults)
        saveNextRefreshAt(now.addingTimeInterval(refreshInterval), to: defaults)
        return next
    }

    static func clearSelection(in defaults: UserDefaults = sharedDefaults) {
        saveSelectedID(nil, to: defaults)
        defaults.removeObject(forKey: refreshAtKey)
    }
}
