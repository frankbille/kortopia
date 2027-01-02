import CardScanner
import CoreImage
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private let pebblit = SavedCard(id: "en/moss1-012", name: "Pebblit", number: "012/098", setID: "moss1", setName: "Moss Hollow",
                                versions: ["normal", "reverse"])
/// A reprint of Pebblit: the same picture in another set.
private let reprint = SavedCard(id: "en/moss2-041", name: "Pebblit", number: "041/120", setID: "moss2", setName: "Moss Ridge",
                                versions: ["normal"])
private let fernox = SavedCard(id: "en/moss1-034", name: "Fernox", number: "034/098", setID: "moss1", setName: "Moss Hollow",
                               versions: ["normal"])

/// The scan screen behind the real pipeline and tracker, joined as `Scanner` joins them. Only what is seen in each frame is made up.
private final class Hand {
    private final class Clock { var time = Date(timeIntervalSince1970: 1000) }
    private final class Updates { var all: [ScanUpdate] = [] }

    /// Between two frames, as on a phone.
    static let frame: TimeInterval = 0.1

    let model: ScanModel
    let pipeline = ScanPipeline()
    private let clock = Clock()
    private let updates = Updates()

    var trade: Trade { model.trade }
    var result: ScanResult? { if case .found(let result) = model.state { result } else { nil } }
    /// The names in the trade, the first added first.
    var added: [String] { trade.cards.map(\.card.id).reversed() }

    init(trading: Bool) throws {
        let owned = portfolio(try .inMemory()), now = { [clock] in clock.time }
        model = ScanModel(portfolio: owned, trade: Trade(portfolio: owned, now: now), answered: { [pipeline] in pipeline.answered($0) },
                          restart: { [pipeline] in pipeline.restart() }, now: now)
        pipeline.load { nil }
        pipeline.begin { [updates, model, pipeline] update in
            updates.all.append(update)
            if !model.receive(update) { pipeline.takeBack() }
        }
        model.setTrading(trading)
    }

    /// Frames that all show the same. What the scanner said about them.
    @discardableResult
    private func see(_ result: FrameResult, _ frames: Int) async -> [ScanTracker.Event] {
        updates.all = []
        for _ in 0..<frames {
            clock.time += Self.frame
            await withCheckedContinuation { done in
                pipeline.queue.async { [pipeline] in
                    // As `process`: no frames are looked at while the user is asked.
                    if !pipeline.asking { pipeline.decide(result, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
                    DispatchQueue.main.async { done.resume() }
                }
            }
        }
        return updates.all.map(\.event).filter { $0 != ScanTracker.Event.none }
    }

    /// The card is held up, and its number is read.
    @discardableResult
    func hold(_ card: SavedCard) async -> [ScanTracker.Event] {
        await see(FrameResult(candidates: [Candidate(card: Card(card), similarity: 0.9)], confirmed: Card(card)), 2)
    }

    /// The card is held up, but its number can't be read, and another one looks the same.
    @discardableResult
    func holdUnread(_ card: SavedCard, like other: SavedCard) async -> [ScanTracker.Event] {
        await see(FrameResult(candidates: [card, other].map { Candidate(card: Card($0), similarity: 0.9) }), 15)
    }

    /// The same, with the other one first among the matches.
    @discardableResult
    func holdUnreadOtherFirst(_ card: SavedCard, like other: SavedCard) async -> [ScanTracker.Event] {
        await see(FrameResult(candidates: [Candidate(card: Card(other), similarity: 0.9), Candidate(card: Card(card), similarity: 0.89)]), 15)
    }

    /// The card is held up, and nothing can be said about it.
    func holdUndecided(_ card: SavedCard, frames: Int = 3) async {
        await see(FrameResult(candidates: [Candidate(card: Card(card), similarity: 0.65)]), frames)
    }

    /// No card is in view.
    func nothing(for seconds: TimeInterval) async {
        await see(FrameResult(candidates: [Candidate(card: Card(fernox), similarity: 0.3)]), Int((seconds / Self.frame).rounded()))
    }

    /// The search is open for a while, and nothing is scanned.
    func search(_ choose: SavedCard?) {
        model.searching = true
        clock.time += 20
        if let choose { model.pickByHand(choose) } else { model.searching = false }
    }

    /// Something else is in front of the scanner for a while, or the app is in the background.
    func lookAway() {
        clock.time += 60
        trade.scansAgain()
    }

    private func asked(_ events: [ScanTracker.Event]) -> Bool { events.contains { if case .choose = $0 { true } else { false } } }

    /// The scanner asks about the card, and the user never hears of it.
    func expectNoQuestion(_ events: [ScanTracker.Event], sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(asked(events), "the scanner has asked", sourceLocation: sourceLocation)
        #expect(model.offer != .choices, sourceLocation: sourceLocation)
        #expect(!pipeline.asking, "it goes on scanning", sourceLocation: sourceLocation)
    }
}

/// Outside a trade: the card that was chosen stays the result.
struct ChosenInHandTests {
    @Test func theCardJustChosenIsNotAskedAbout() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        hand.expectNoQuestion(await hand.holdUnread(pebblit, like: reprint))
        #expect(hand.result?.card.id == pebblit.id && hand.result?.byHand == true)
        // Whichever of them the scanner puts first.
        await hand.nothing(for: 0.1)
        await hand.holdUnread(reprint, like: pebblit)
        #expect(hand.result?.card.id == pebblit.id && hand.model.recent.count == 1)
    }

    @Test func norOneChosenBeforeTheLast() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        hand.search(fernox)
        // Pebblit is still the one that is held.
        hand.expectNoQuestion(await hand.holdUnread(pebblit, like: reprint))
        #expect(hand.result?.card.id == fernox.id && hand.result?.byHand == true)
    }

    @Test func aCardHeldUpLaterIsAskedAbout() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        await hand.nothing(for: 1)
        #expect(hand.result?.card.id == pebblit.id)
        await hand.holdUnread(pebblit, like: reprint)
        #expect(hand.model.offer == .choices)
    }

    /// A question that leaves the chosen card out does not replace it while the scanner still sees it.
    @Test func aQuestionThatLeavesOutTheChosenCardDoesNotReplaceIt() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        let update = ScanUpdate(event: .choose([Card(reprint), Card(fernox)]), present: true,
                                alike: [Card(reprint), Card(pebblit), Card(fernox)])
        #expect(hand.model.receive(update))
        #expect(hand.model.offer != .choices)
        #expect(hand.result?.card.id == pebblit.id && hand.result?.byHand == true)
    }

    @Test func aQuestionWithoutTheChosenCardIsAsked() async throws {
        let hand = try Hand(trading: false)
        hand.search(fernox)
        await hand.holdUnread(pebblit, like: reprint)
        #expect(hand.model.offer == .choices)
    }

    @Test func afterAnotherCardWasScannedItIsAskedAbout() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        // One takes the place of the other, without an empty frame in between.
        await hand.hold(fernox)
        #expect(hand.result?.card.id == fernox.id)
        await hand.holdUnread(pebblit, like: reprint)
        #expect(hand.model.offer == .choices)
    }

    @Test func afterItWasPutAsideItIsAskedAbout() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        hand.model.discard()
        await hand.holdUnread(pebblit, like: reprint)
        #expect(hand.model.offer == .choices)
    }

    @Test func aCardPutAsideIsStillInTheHandWhenAnotherIsChosen() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        hand.model.discard()
        hand.search(fernox)
        hand.expectNoQuestion(await hand.holdUnread(pebblit, like: reprint))
        #expect(hand.result?.card.id == fernox.id && hand.result?.byHand == true)
    }

    @Test func itCountsInATradeThatIsBegun() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        hand.model.setTrading(true)
        // The card in view counts in the mode that is on.
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id])
    }

    @Test func withoutAResultToKeepItIsAskedAbout() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        // The scanner stopped working for a moment, which takes the result away.
        hand.model.receive(ScanUpdate(failure: "no graphics"))
        await hand.holdUnread(pebblit, like: reprint)
        #expect(hand.model.offer == .choices)
    }

    @Test func aNewChoiceIsInTheHandAlthoughTheOneBeforeHasBeenAway() async throws {
        let hand = try Hand(trading: false)
        hand.search(pebblit)
        await hand.nothing(for: 1)
        hand.search(fernox)
        // Frames that say nothing don't take it away, as they would the one before.
        await hand.holdUndecided(pebblit, frames: 5)
        #expect(hand.result?.card.id == fernox.id && hand.result?.byHand == true)
    }
}

/// In a trade: the card that was chosen is in it once.
struct ChosenInTradeTests {
    @Test func theCardJustChosenIsNotAskedAbout() async throws {
        let hand = try Hand(trading: true)
        hand.search(pebblit)
        hand.expectNoQuestion(await hand.holdUnread(pebblit, like: reprint))
        #expect(hand.added == [pebblit.id])
        // Its number can be read after all.
        await hand.nothing(for: 0.5)
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id])
    }

    @Test func theTimeInTheSearchIsNotTimeAway() async throws {
        let hand = try Hand(trading: true)
        await hand.holdUndecided(pebblit)
        // The phone was tilted when the search was opened.
        await hand.nothing(for: 0.2)
        hand.search(pebblit)
        #expect(await hand.hold(pebblit) == [.accept(Card(pebblit), how: .number)])
        #expect(hand.added == [pebblit.id])
    }

    @Test func norIsTheTimeInTheSearchForAScannedCard() async throws {
        let hand = try Hand(trading: true)
        await hand.hold(pebblit)
        // Gone long enough for the scanner to report it again, but not for another copy.
        await hand.nothing(for: 0.5)
        hand.search(fernox)
        #expect(await hand.hold(pebblit) == [.accept(Card(pebblit), how: .number)])
        #expect(hand.added == [pebblit.id, fernox.id])
    }

    @Test func norIsTimeWhenNothingIsScanned() async throws {
        let hand = try Hand(trading: true)
        hand.search(pebblit)
        await hand.nothing(for: 0.5)
        // Another screen, or the app in the background.
        hand.lookAway()
        #expect(await hand.hold(pebblit) == [.accept(Card(pebblit), how: .number)])
        #expect(hand.added == [pebblit.id])
    }

    @Test func everyCardChosenWhileOneIsHeldIsInTheHand() async throws {
        let hand = try Hand(trading: true)
        await hand.holdUndecided(pebblit)
        hand.search(pebblit)
        hand.search(fernox)
        #expect(await hand.hold(pebblit) == [.accept(Card(pebblit), how: .number)])
        #expect(hand.added == [pebblit.id, fernox.id])
        // And the other one, held up right after.
        await hand.hold(fernox)
        #expect(hand.added == [pebblit.id, fernox.id])
    }

    @Test func aCardChosenBeforeTheLastIsNotAskedAbout() async throws {
        let hand = try Hand(trading: true)
        hand.search(pebblit)
        hand.search(fernox)
        hand.expectNoQuestion(await hand.holdUnread(pebblit, like: reprint))
        #expect(hand.added == [pebblit.id, fernox.id])
    }

    /// Another version held up right after the scanned one is asked about, not answered away with the held card.
    @Test func aVersionHeldUpRightAfterIsAskedAbout() async throws {
        let hand = try Hand(trading: true)
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id])
        let events = await hand.holdUnreadOtherFirst(pebblit, like: reprint)
        #expect(events.contains { if case .choose = $0 { true } else { false } })
        #expect(hand.model.offer == .choices)
        #expect(hand.added == [pebblit.id])
    }

    /// A question about the card that is held is answered by itself: it is that one still.
    @Test func aQuestionAboutTheHeldCardIsAnsweredByItself() async throws {
        let hand = try Hand(trading: true)
        await hand.hold(pebblit)
        await hand.nothing(for: 0.5)  // gone long enough for the scanner to report again, not for another copy
        let events = await hand.holdUnread(pebblit, like: reprint)
        #expect(events.contains { if case .choose = $0 { true } else { false } })
        #expect(hand.model.offer != .choices)
        #expect(hand.added == [pebblit.id])
    }

    /// The same when the reprint is a little more alike, so the held card is not first among the choices: the
    /// question came with no number read and nothing reported before it, so it is answered with the card that
    /// is held, wherever it is in the list, as on main.
    @Test func aQuestionWithoutANumberReadIsAnsweredWithTheHeldCard() async throws {
        let hand = try Hand(trading: true)
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id])
        await hand.nothing(for: 0.5)
        let events = await hand.holdUnreadOtherFirst(pebblit, like: reprint)
        #expect(events.contains { if case .choose = $0 { true } else { false } })
        #expect(hand.model.offer != .choices)
        #expect(hand.added == [pebblit.id])
    }

    /// In a trade too: a card chosen by hand that is still in view is not replaced by a question that leaves it out.
    @Test func aQuestionThatLeavesOutTheChosenCardDoesNotReplaceItInATrade() async throws {
        let hand = try Hand(trading: true)
        hand.search(pebblit)
        #expect(hand.added == [pebblit.id])
        let update = ScanUpdate(event: .choose([Card(reprint), Card(fernox)]), present: true,
                                alike: [Card(reprint), Card(pebblit), Card(fernox)])
        #expect(hand.model.receive(update))
        #expect(hand.model.offer != .choices)
        #expect(hand.added == [pebblit.id])
    }

    @Test func aSecondCopyScannedLaterIsAdded() async throws {
        let hand = try Hand(trading: true)
        hand.search(pebblit)
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id])
        await hand.nothing(for: 1)
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id, pebblit.id])
    }

    @Test func aSecondCopyIsAskedAboutWhenItCannotBeRead() async throws {
        let hand = try Hand(trading: true)
        hand.search(pebblit)
        await hand.nothing(for: 1)
        await hand.holdUnread(pebblit, like: reprint)
        #expect(hand.model.offer == .choices)
    }

    @Test func aSecondCopyAfterAnotherCardIsAdded() async throws {
        let hand = try Hand(trading: true)
        hand.search(pebblit)
        // One takes the place of the other, without a moment in between, as with scanned cards.
        await hand.hold(fernox)
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id, fernox.id, pebblit.id])
    }

    @Test func aCopyThatWasAwayBeforeTheSearchIsAnotherOne() async throws {
        let hand = try Hand(trading: true)
        await hand.hold(pebblit)
        await hand.nothing(for: 1)
        // No card was in view when the search was opened: Pebblit had been put down long before.
        hand.search(fernox)
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id, fernox.id, pebblit.id])
    }

    @Test func everyChoiceByHandIsAdded() async throws {
        let hand = try Hand(trading: true)
        await hand.hold(pebblit)
        hand.search(pebblit)
        hand.search(pebblit)
        #expect(hand.added == [pebblit.id, pebblit.id, pebblit.id])
    }

    @Test func theCardInTheHandCanBeginTheNextTrade() async throws {
        let hand = try Hand(trading: true)
        hand.search(pebblit)
        await hand.hold(pebblit)
        hand.model.cancelTrade()
        hand.model.setTrading(true)
        await hand.hold(pebblit)
        #expect(hand.added == [pebblit.id])
    }
}
