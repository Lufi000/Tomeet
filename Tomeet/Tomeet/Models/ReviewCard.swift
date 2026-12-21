import Foundation
import SwiftData

/// 一张复习卡片。正面是线索，背面是要回忆的内容。
///
/// 卡片从 `NoteView` 的 `groups` 聚合结果构造，不另起数据源。
struct ReviewCard: Identifiable, Equatable {
    enum Kind: Equatable {
        case highlight
        case reflection
    }

    /// 正面线索。高亮有备注时用原文引出备注；其余用书名作为提取线索。
    enum Front: Equatable {
        case quote(String)
        case bookCue
    }

    /// 背面答案。正常是用户写的备注/读后感；无备注高亮降级为原文本身。
    enum Back: Equatable {
        case note(String)
        case quote(String)
    }

    let id: UUID
    let kind: Kind
    let bookTitle: String
    let front: Front
    let back: Back
    let rating: Int?
    let date: Date
    let highlightColor: HighlightColor?

    /// 高亮卡：
    /// - 有备注：正面原文 + 出处，背面备注。
    /// - 无备注：降级为反向卡 —— 正面书名 + 日期作线索，背面原文。
    ///   这样每张卡仍有可核对的目标，不会出现「翻面才发现没答案」的死胡同。
    init?(highlight: Highlight, bookTitle: String) {
        guard let quote = Self.trimmed(highlight.text) else { return nil }
        let note = Self.trimmed(highlight.note)
        self.init(
            id: highlight.id,
            kind: .highlight,
            bookTitle: bookTitle,
            front: note == nil ? .bookCue : .quote(quote),
            back: note.map(Back.note) ?? .quote(quote),
            rating: nil,
            date: highlight.createdAt,
            highlightColor: highlight.color
        )
    }

    /// 读后感卡：正面书名 + 评分，背面正文。只有评分、没有正文的记录不进复习集。
    init?(reflection: Reflection, bookTitle: String) {
        guard let note = Self.trimmed(reflection.note) else { return nil }
        self.init(
            id: reflection.id,
            kind: .reflection,
            bookTitle: bookTitle,
            front: .bookCue,
            back: .note(note),
            rating: reflection.rating,
            date: reflection.date,
            highlightColor: nil
        )
    }

    private init(
        id: UUID,
        kind: Kind,
        bookTitle: String,
        front: Front,
        back: Back,
        rating: Int?,
        date: Date,
        highlightColor: HighlightColor?
    ) {
        self.id = id
        self.kind = kind
        self.bookTitle = bookTitle
        self.front = front
        self.back = back
        self.rating = rating
        self.date = date
        self.highlightColor = highlightColor
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// 自评结果。只做本轮统计，不做间隔重复调度。
enum ReviewRating: String, Equatable {
    case remembered
    case forgot
}

struct ReviewResult: Equatable {
    let cardID: UUID
    let rating: ReviewRating
    let date: Date
}

/// 一轮翻卡复习的状态机：看正面 → 翻面 → 自评 → 下一张。
struct ReviewSession {
    /// 完整牌堆；`restart()` 会回到这里。
    private(set) var cards: [ReviewCard]
    /// 当前这一轮实际要过的卡片（「重练不会的」会临时缩小它）。
    private(set) var round: [ReviewCard]
    private(set) var currentIndex = 0
    private(set) var isRevealed = false
    private(set) var results: [ReviewResult] = []

    init(cards: [ReviewCard] = []) {
        self.cards = cards
        self.round = cards
    }

    var currentCard: ReviewCard? {
        guard currentIndex < round.count else { return nil }
        return round[currentIndex]
    }

    var totalCount: Int { round.count }
    var answeredCount: Int { results.count }

    /// 当前卡片序号（从 1 开始）。一轮结束后停在最后一张的序号。
    var position: Int {
        guard !round.isEmpty else { return 0 }
        return min(results.count + 1, round.count)
    }

    var rememberedCount: Int {
        results.filter { $0.rating == .remembered }.count
    }

    var forgotCount: Int {
        results.filter { $0.rating == .forgot }.count
    }

    var isFinished: Bool {
        !round.isEmpty && results.count >= round.count
    }

    mutating func reveal() {
        guard currentCard != nil, !isFinished, !isRevealed else { return }
        isRevealed = true
    }

    /// 只有翻面看到答案后才能自评；每次自评都记录在本轮结果里。
    mutating func rate(_ rating: ReviewRating, at date: Date = .now) {
        guard let card = currentCard, isRevealed, !isFinished else { return }
        results.append(ReviewResult(cardID: card.id, rating: rating, date: date))
        currentIndex += 1
        isRevealed = false
    }

    /// 重开完整牌堆。即使上一轮只重练了不会的卡片，也回到全部卡片。
    mutating func restart() {
        round = cards
        currentIndex = 0
        isRevealed = false
        results = []
    }

    /// 同一轮内立即重练没记住的卡片。不是间隔重复调度，只是失败后的再提取。
    mutating func restartMissed() {
        let missedIDs = Set(results.filter { $0.rating == .forgot }.map(\.cardID))
        guard !missedIDs.isEmpty else { return }
        round = cards.filter { missedIDs.contains($0.id) }
        currentIndex = 0
        isRevealed = false
        results = []
    }

    /// 笔记集合变化时同步卡片：内容没变保留进度，变了就重新开始。
    mutating func update(cards newCards: [ReviewCard]) {
        guard newCards != cards else { return }
        self = ReviewSession(cards: newCards)
    }
}

/// Note 页的两种展示模式。
enum NoteDisplayMode: String, CaseIterable {
    case list
    case cards
}

/// 记住上次选择的 Note 模式（UserDefaults）。
enum NoteDisplayPreferences {
    static let key = "note.displayMode"

    static func mode(in defaults: UserDefaults = .standard) -> NoteDisplayMode {
        defaults.string(forKey: key).flatMap(NoteDisplayMode.init(rawValue:)) ?? .list
    }

    static func setMode(_ mode: NoteDisplayMode, in defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: key)
    }
}
