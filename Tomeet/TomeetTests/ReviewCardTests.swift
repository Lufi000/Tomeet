import Foundation
import Testing
@testable import Tomeet

@MainActor
struct ReviewCardTests {

    // MARK: - 卡片构造

    @Test func highlightWithNoteUsesQuoteFrontAndNoteBack() {
        let highlight = Highlight(
            bookID: UUID(),
            chapterIndex: 1,
            charOffset: 10,
            length: 20,
            color: .blue,
            text: "  A highlighted line.  ",
            note: "  What I made of it. \n"
        )

        let card = ReviewCard(highlight: highlight, bookTitle: "Pride and Prejudice")

        #expect(card?.id == highlight.id)
        #expect(card?.kind == .highlight)
        #expect(card?.bookTitle == "Pride and Prejudice")
        #expect(card?.front == .quote("A highlighted line."))
        #expect(card?.back == .note("What I made of it."))
        #expect(card?.rating == nil)
        #expect(card?.highlightColor == .blue)
        #expect(card?.date == highlight.createdAt)
    }

    /// 高亮没有备注时降级为反向卡：书名作线索，原文作答案。
    @Test func highlightWithoutNoteBecomesReverseCard() {
        let bare = Highlight(
            bookID: UUID(), chapterIndex: 0, charOffset: 0, length: 5,
            text: "  Only a quote.  ", note: nil
        )
        let blank = Highlight(
            bookID: UUID(), chapterIndex: 0, charOffset: 0, length: 5,
            text: "Only a quote.", note: "  \n "
        )

        let bareCard = ReviewCard(highlight: bare, bookTitle: "Book")
        #expect(bareCard?.front == .bookCue)
        #expect(bareCard?.back == .quote("Only a quote."))
        #expect(bareCard?.kind == .highlight)
        #expect(bareCard?.highlightColor == .yellow)

        let blankCard = ReviewCard(highlight: blank, bookTitle: "Book")
        #expect(blankCard?.front == .bookCue)
        #expect(blankCard?.back == .quote("Only a quote."))
    }

    @Test func highlightWithEmptyTextIsExcluded() {
        let highlight = Highlight(
            bookID: UUID(), chapterIndex: 0, charOffset: 0, length: 5,
            text: " \n ", note: "Some note"
        )
        #expect(ReviewCard(highlight: highlight, bookTitle: "Book") == nil)
    }

    @Test func reflectionWithTextUsesBookCueFrontAndNoteBack() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let reflection = Reflection(
            date: date,
            bookID: UUID(),
            bookTitle: "A Room with a View",
            rating: 4,
            note: "  A quiet novel about convention. \n"
        )

        let card = ReviewCard(reflection: reflection, bookTitle: "A Room with a View")

        #expect(card?.id == reflection.id)
        #expect(card?.kind == .reflection)
        #expect(card?.bookTitle == "A Room with a View")
        #expect(card?.front == .bookCue)
        #expect(card?.back == .note("A quiet novel about convention."))
        #expect(card?.rating == 4)
        #expect(card?.highlightColor == nil)
        #expect(card?.date == date)
    }

    /// 只有评分、没有正文的读后感没有可核对的反面答案，不进复习集。
    @Test func ratingOnlyReflectionIsExcluded() {
        let reflection = Reflection(
            date: .now, bookID: UUID(), bookTitle: "Book", rating: 5, note: " \n "
        )
        #expect(ReviewCard(reflection: reflection, bookTitle: "Book") == nil)
    }

    // MARK: - 一轮复习状态机

    private func makeCards(_ count: Int) -> [ReviewCard] {
        (0..<count).map { index in
            let highlight = Highlight(
                bookID: UUID(), chapterIndex: 0, charOffset: index, length: 1,
                text: "Quote \(index)", note: "Note \(index)"
            )
            return ReviewCard(highlight: highlight, bookTitle: "Book \(index)")!
        }
    }

    private func answer(_ session: inout ReviewSession, _ rating: ReviewRating) {
        session.reveal()
        session.rate(rating)
    }

    @Test func startsOnFirstCardUnrevealed() {
        let cards = makeCards(3)
        let session = ReviewSession(cards: cards)

        #expect(session.currentCard?.id == cards[0].id)
        #expect(session.position == 1)
        #expect(session.totalCount == 3)
        #expect(session.isRevealed == false)
        #expect(session.results.isEmpty)
        #expect(session.isFinished == false)
    }

    /// 先翻面看到答案，才允许自评（反馈时机）。
    @Test func ratingBeforeRevealIsIgnored() {
        var session = ReviewSession(cards: makeCards(2))
        let early = Date(timeIntervalSince1970: 100)

        session.rate(.remembered, at: early)

        #expect(session.results.isEmpty)
        #expect(session.currentCard?.id == session.cards[0].id)
        #expect(session.isFinished == false)
    }

    @Test func revealThenRateRecordsResultAndAdvances() {
        var session = ReviewSession(cards: makeCards(2))
        let first = Date(timeIntervalSince1970: 100)
        let second = Date(timeIntervalSince1970: 200)

        session.reveal()
        #expect(session.isRevealed)

        session.rate(.remembered, at: first)

        #expect(session.results == [ReviewResult(cardID: session.cards[0].id, rating: .remembered, date: first)])
        #expect(session.answeredCount == 1)
        #expect(session.rememberedCount == 1)
        #expect(session.forgotCount == 0)
        #expect(session.position == 2)
        #expect(session.currentCard?.id == session.cards[1].id)
        #expect(session.isRevealed == false)
        #expect(session.isFinished == false)

        session.reveal()
        session.rate(.forgot, at: second)

        #expect(session.results.count == 2)
        #expect(session.results[1] == ReviewResult(cardID: session.cards[1].id, rating: .forgot, date: second))
        #expect(session.rememberedCount == 1)
        #expect(session.forgotCount == 1)
        #expect(session.isFinished)
        #expect(session.currentCard == nil)
    }

    @Test func revealIsIdempotentAndFinishedSessionIgnoresFurtherInput() {
        var session = ReviewSession(cards: makeCards(1))

        session.reveal()
        session.reveal()
        #expect(session.isRevealed)

        session.rate(.forgot, at: .now)
        #expect(session.isFinished)

        let results = session.results
        session.reveal()
        session.rate(.remembered, at: .now)
        #expect(session.results == results)
        #expect(session.isRevealed == false)
    }

    @Test func restartClearsRoundResultsAndReturnsToFirstCard() {
        var session = ReviewSession(cards: makeCards(2))
        answer(&session, .remembered)
        answer(&session, .forgot)

        session.restart()

        #expect(session.results.isEmpty)
        #expect(session.rememberedCount == 0)
        #expect(session.forgotCount == 0)
        #expect(session.position == 1)
        #expect(session.currentCard?.id == session.cards[0].id)
        #expect(session.isRevealed == false)
        #expect(session.isFinished == false)
    }

    /// 收尾态「重练不会的」：只保留本轮没记住的卡片，顺序不变。
    @Test func restartMissedKeepsOnlyForgotCardsInOriginalOrder() {
        let cards = makeCards(3)
        var session = ReviewSession(cards: cards)
        answer(&session, .forgot)
        answer(&session, .remembered)
        answer(&session, .forgot)
        #expect(session.isFinished)

        session.restartMissed()

        #expect(session.totalCount == 2)
        #expect(session.currentCard?.id == cards[0].id)
        #expect(session.position == 1)
        #expect(session.isRevealed == false)
        #expect(session.results.isEmpty)
        #expect(session.isFinished == false)

        answer(&session, .remembered)
        #expect(session.currentCard?.id == cards[2].id)
        #expect(session.position == 2)
    }

    /// 重练不会的之后点「再来一轮」仍回到完整牌堆。
    @Test func restartRestoresFullDeckAfterMissedRound() {
        let cards = makeCards(3)
        var session = ReviewSession(cards: cards)
        answer(&session, .forgot)
        answer(&session, .remembered)
        answer(&session, .remembered)

        session.restartMissed()
        #expect(session.totalCount == 1)

        answer(&session, .forgot)
        #expect(session.isFinished)

        session.restart()

        #expect(session.totalCount == 3)
        #expect(session.currentCard?.id == cards[0].id)
        #expect(session.results.isEmpty)
        #expect(session.isRevealed == false)
        #expect(session.isFinished == false)
    }

    @Test func restartMissedDoesNothingWhenNothingWasMissed() {
        var session = ReviewSession(cards: makeCards(2))
        answer(&session, .remembered)
        answer(&session, .remembered)
        let results = session.results

        session.restartMissed()

        #expect(session.isFinished)
        #expect(session.results == results)
        #expect(session.totalCount == 2)
    }

    @Test func updatingWithSameCardsPreservesProgressButNewDeckResets() {
        let cards = makeCards(2)
        var session = ReviewSession(cards: cards)
        answer(&session, .remembered)

        session.update(cards: cards)
        #expect(session.results.count == 1)
        #expect(session.position == 2)

        answer(&session, .forgot)
        session.restartMissed()
        #expect(session.totalCount == 1)

        let changed = makeCards(3)
        session.update(cards: changed)
        #expect(session.cards == changed)
        #expect(session.totalCount == 3)
        #expect(session.results.isEmpty)
        #expect(session.position == 1)
        #expect(session.isRevealed == false)
    }

    @Test func emptyDeckIsNotEmptyStateButNotFinished() {
        let session = ReviewSession()
        #expect(session.currentCard == nil)
        #expect(session.isFinished == false)
        #expect(session.totalCount == 0)
    }

    // MARK: - 模式持久化

    @Test func displayModeDefaultsToList() {
        let suite = "ReviewCardTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(NoteDisplayPreferences.mode(in: defaults) == .list)
    }

    @Test func displayModeRoundTripsThroughUserDefaults() {
        let suite = "ReviewCardTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        NoteDisplayPreferences.setMode(.cards, in: defaults)
        #expect(NoteDisplayPreferences.mode(in: defaults) == .cards)

        NoteDisplayPreferences.setMode(.list, in: defaults)
        #expect(NoteDisplayPreferences.mode(in: defaults) == .list)
    }

    @Test func unknownStoredDisplayModeFallsBackToList() {
        let suite = "ReviewCardTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("gallery", forKey: NoteDisplayPreferences.key)
        #expect(NoteDisplayPreferences.mode(in: defaults) == .list)
    }
}
