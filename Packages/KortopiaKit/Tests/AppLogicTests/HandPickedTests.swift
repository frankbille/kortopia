import CardScanner
import CoreImage
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private let pebblit = SavedCard(id: "en/moss1-012", name: "Pebblit", number: "012/098", setID: "moss1", setName: "Moss Hollow",
                                versions: ["normal", "reverse"])
private let fernox = SavedCard(id: "en/moss1-034", name: "Fernox", number: "034/098", setID: "moss1", setName: "Moss Hollow",
                               versions: ["normal"])

/// The scan screen with a log, and a card chosen by hand now and then.
private final class Picking {
    let directory = FileManager.default.temporaryDirectory.appending(path: "HandPickedTests-\(UUID().uuidString)")
    let log: ScanLog
    let database: PortfolioDatabase
    let owned: Portfolio
    let model: ScanModel

    init(catalog: Catalog = .inMemory()) throws {
        log = ScanLog(directory: directory)
        database = try .inMemory()
        owned = portfolio(database, catalog: catalog)
        model = ScanModel(portfolio: owned, log: log, now: stepping())
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    /// Every line in the log.
    var lines: [ScanLogLine] {
        log.flush()
        let file = (try? Data(contentsOf: log.directory.appending(path: "log.jsonl"))) ?? Data()
        return file.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(ScanLogLine.self, from: $0) }
    }

    var result: ScanResult? { if case .found(let result) = model.state { result } else { nil } }
}

private extension ScanModel {
    var picked: ScanResult? { if case .found(let result) = state { result } else { nil } }
}

/// The updates the pipeline delivered, and what the model answered to each.
private final class SeenUpdates { var all: [ScanUpdate] = [], returns: [Bool] = [] }

/// Waits until the pipeline has done this on its own queue, and has delivered to the main actor.
private func onQueue(_ pipeline: ScanPipeline, _ work: @escaping @Sendable (ScanPipeline) -> Void) async {
    await withCheckedContinuation { done in
        pipeline.queue.async {
            work(pipeline)
            DispatchQueue.main.async { done.resume() }
        }
    }
}

/// A clock the test moves itself.
private final class PickClock { var time = Date(timeIntervalSince1970: 1000) }

/// Trade mode with a portfolio and a clock of its own.
private struct TradingPicking {
    let clock = PickClock()
    let trade: Trade
    let model: ScanModel

    init() throws {
        let database = try PortfolioDatabase.inMemory()
        let owned = portfolio(database)
        trade = Trade(portfolio: owned, now: { [clock] in clock.time })
        model = ScanModel(portfolio: owned, trade: trade, now: { [clock] in clock.time })
        model.setTrading(true)
    }

    func accept(_ card: Card, stamp: String = "1") -> ScanUpdate {
        ScanUpdate(event: .accept(card, how: .number), present: true, stamp: stamp)
    }
}

struct HandPickedTests {
    @Test func chosenByHandItBecomesTheResult() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        let result = try #require(picking.result)
        #expect(result.byHand && result.card.id == pebblit.id && result.version == "normal" && !result.numberOnly)
        #expect(picking.model.foundCount == 1)
        // It is in the scanned cards, marked as chosen by hand.
        #expect(picking.model.recent.count == 1 && picking.model.recent[0].byHand && picking.model.recent[0].card.id == pebblit.id)
        // "Wrong card" makes no sense for a card the user chose: it does nothing.
        picking.model.reject()
        #expect(picking.result != nil && picking.model.rejected == nil && picking.model.recent.count == 1)
    }

    @Test func addingAndUndoingWorkAsForAScan() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        #expect(picking.model.add())
        #expect(picking.owned.owned(pebblit.id) == ["normal": 1])
        #expect(picking.result?.addedCount == 1)
        // The addition has no scan behind it.
        #expect(picking.owned.additions.count == 1 && picking.owned.additions[0].stamp == nil)
        #expect(picking.model.undo())
        #expect(picking.owned.owned(pebblit.id).isEmpty && picking.result?.addedCount == 0)
    }

    @Test func nothingIsLoggedOrSent() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        picking.model.add()
        picking.model.undo()
        picking.model.add()
        // No scan, no confirmed, no undone: a card found by hand says nothing about the scanner.
        #expect(picking.lines.isEmpty)
        // ScanAnswers follows the additions, and still says nothing.
        picking.owned.answers?.follow(picking.owned.additions)
        #expect(picking.lines.isEmpty)
    }

    @Test func theScannerReportingTheSameCardChangesNothing() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        // The card is still in the hand, and the scanner reports it: that must not turn the choice into a scan.
        picking.model.receive(ScanUpdate(event: .accept(Card(pebblit), how: .number), present: true, stamp: "99"))
        let result = try #require(picking.result)
        #expect(result.byHand && result.card.id == pebblit.id)
        // Still only the choice in the scanned cards, with no scan behind it, and nothing logged.
        #expect(picking.model.recent.count == 1 && picking.model.recent[0].byHand && picking.model.recent[0].stamp == nil
            && picking.lines.isEmpty)
    }

    @Test func anUndecidedCardDoesNotReplaceIt() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        // Frames the scanner cannot decide about say nothing about the card chosen by hand: it stays, however many come.
        for _ in 0..<5 {
            picking.model.receive(ScanUpdate(present: true, other: true))
            let result = try #require(picking.result)
            #expect(result.byHand && result.card.id == pebblit.id)
        }
    }

    @Test func aRecognisedCardReplacesIt() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        // Another card, really recognised: it takes the panel over, as a scan of its own.
        picking.model.receive(ScanUpdate(event: .accept(Card(fernox), how: .number), present: true, stamp: "99"))
        let result = try #require(picking.result)
        #expect(!result.byHand && result.card.id == fernox.id)
    }

    @Test func emptyFramesDoNotTakeItAway() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        // Frames with no card in view never take a chosen card off the panel, however many come, like a scanned card.
        for _ in 0..<20 {
            picking.model.receive(ScanUpdate())
            let result = try #require(picking.result)
            #expect(result.byHand && result.card.id == pebblit.id)
        }
    }

    @Test func whenTheCardHasBeenAwayUndecidedFramesReplaceIt() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        // The card is put away: the choice stays on the panel, like a scanned card does.
        for _ in 0..<ScanModel.goneUpdates {
            picking.model.receive(ScanUpdate())
            #expect(picking.result != nil)
        }
        // Once it has been away, frames the scanner is undecided about count as another card, as for a scanned one.
        // One of them is not enough yet.
        picking.model.receive(ScanUpdate(present: true, other: true))
        let result = try #require(picking.result)
        #expect(result.byHand && result.card.id == pebblit.id)
        picking.model.receive(ScanUpdate(present: true, other: true))
        #expect(picking.model.state == .looking)
        #expect(picking.result == nil)
    }

    @Test func undecidedFramesFromTheScannerDoNotReplaceIt() async throws {
        let picking = try Picking()
        let pipeline = ScanPipeline()
        let seen = SeenUpdates()
        pipeline.load { nil }
        pipeline.begin { [seen, model = picking.model] update in
            seen.all.append(update)
            model.receive(update)
        }
        picking.model.pickByHand(pebblit)
        // A card in view the scanner cannot decide about: present, no event, nothing settled.
        let undecided = FrameResult(candidates: [Candidate(card: Card(fernox), similarity: 0.65)])
        for _ in 0..<3 {
            await onQueue(pipeline) { $0.decide(undecided, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
            // The frames really are the undecided ones that must not take the choice away.
            let update = try #require(seen.all.last)
            #expect(update.present && update.other && update.event == ScanTracker.Event.none)
            let result = try #require(picking.result)
            #expect(result.byHand && result.card.id == pebblit.id)
        }
        // A different card, recognised: it replaces the choice with a scan of its own.
        let recognised = FrameResult(candidates: [Candidate(card: Card(fernox), similarity: 0.9)], confirmed: Card(fernox))
        await onQueue(pipeline) { $0.decide(recognised, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
        #expect(seen.all.last?.event == .accept(Card(fernox), how: .number))
        let result = try #require(picking.result)
        #expect(!result.byHand && result.card.id == fernox.id)
    }

    @Test func noCardFramesFromTheScannerDoNotReplaceIt() async throws {
        let picking = try Picking()
        let pipeline = ScanPipeline()
        let seen = SeenUpdates()
        pipeline.load { nil }
        pipeline.begin { [seen, model = picking.model] update in
            seen.all.append(update)
            model.receive(update)
        }
        picking.model.pickByHand(pebblit)
        // Frames with no card in view: the choice stays, however many come.
        let noCard = FrameResult(candidates: [Candidate(card: Card(fernox), similarity: 0.3)])
        for _ in 0..<10 {
            await onQueue(pipeline) { $0.decide(noCard, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
            let update = try #require(seen.all.last)
            #expect(!update.present && update.event == ScanTracker.Event.none)
            let result = try #require(picking.result)
            #expect(result.byHand && result.card.id == pebblit.id)
        }
        // The card has been away: undecided frames count as another card now, as for a scanned one.
        // The first leaves the choice, the second replaces it.
        let undecided = FrameResult(candidates: [Candidate(card: Card(fernox), similarity: 0.65)])
        await onQueue(pipeline) { $0.decide(undecided, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
        let result = try #require(picking.result)
        #expect(result.byHand && result.card.id == pebblit.id)
        await onQueue(pipeline) { $0.decide(undecided, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
        #expect(picking.model.state == .looking)
        #expect(picking.result == nil)
    }

    @Test func aScannerReportAfterwardsMakesARealScan() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        picking.model.discard()
        #expect(picking.result == nil)
        // The camera sees the same card now: a real scan of its own, with its frame, next to the choice, not instead of it.
        picking.model.receive(ScanUpdate(event: .accept(Card(pebblit), how: .number), present: true, stamp: "99"))
        let result = try #require(picking.result)
        #expect(!result.byHand && result.card.id == pebblit.id)
        // Both are in the scanned cards, the real scan newest first: it did not reuse or convert the choice's entry.
        #expect(picking.model.recent.count == 2)
        let real = try #require(picking.model.recent.first), chosen = try #require(picking.model.recent.last)
        #expect(real.id != chosen.id && !real.byHand && real.stamp == "99" && real.card.id == pebblit.id)
        #expect(chosen.byHand && chosen.stamp == nil && chosen.card.id == pebblit.id)
    }

    @Test func discardingItGoesBackToScanning() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        picking.model.add()
        // The X on the panel: back to scanning. What was added stays, and no scan is behind any of it.
        picking.model.discard()
        #expect(picking.model.state == .idle)
        #expect(picking.result == nil)
        // The choice stays in the scanned cards, marked as chosen by hand.
        #expect(picking.model.recent.count == 1 && picking.model.recent[0].byHand)
        #expect(picking.owned.owned(pebblit.id) == ["normal": 1])
        #expect(picking.lines.isEmpty)
    }

    @Test func aListedChoiceCanBeAddedToAndUndoneFrom() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        let id = try #require(picking.model.recent.first).id
        // From the list, like from a scanned card.
        #expect(picking.model.add(to: id, version: "normal"))
        #expect(picking.model.add(to: id, version: "reverse"))
        #expect(picking.owned.owned(pebblit.id) == ["normal": 1, "reverse": 1])
        // It counts among the listed cards with something added, like a scanned one.
        #expect(picking.model.addedScans == 1)
        // No scan behind any of it: no stamp on the additions, and nothing logged.
        #expect(picking.owned.additions.count == 2 && picking.owned.additions.allSatisfy { $0.stamp == nil })
        #expect(picking.lines.isEmpty)
        #expect(picking.model.undo(from: id, version: "normal"))
        #expect(picking.owned.owned(pebblit.id) == ["reverse": 1])
        #expect(picking.lines.isEmpty)
        // The row stays in the list, in its place.
        #expect(picking.model.recent.count == 1 && picking.model.recent[0].id == id && picking.model.recent[0].byHand)
    }

    @Test func rejectingAListedChoiceDoesNothing() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        picking.model.add()
        let id = try #require(picking.model.recent.first).id
        // "Wrong card" makes no sense for a card the user chose: nothing is taken back, and the row stays.
        picking.model.reject()
        #expect(picking.model.rejected == nil)
        #expect(picking.result?.card.id == pebblit.id && picking.result?.byHand == true)
        #expect(picking.owned.owned(pebblit.id) == ["normal": 1])
        #expect(picking.model.recent.count == 1 && picking.model.recent[0].id == id && picking.model.recent[0].byHand)
        #expect(picking.lines.isEmpty)
    }

    @Test func removingAListedChoiceCanBeUndone() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        let id = try #require(picking.model.recent.first).id
        // Out of the list like a scanned card, and back again. The panel still shows it meanwhile.
        picking.model.remove([id])
        #expect(picking.model.recent.isEmpty && picking.model.lastRemoval == 1)
        #expect(picking.result?.card.id == pebblit.id)
        picking.model.undoRemoval()
        #expect(picking.model.recent.count == 1 && picking.model.recent[0].id == id && picking.model.recent[0].byHand)
        #expect(picking.model.lastRemoval == nil)
    }

    @Test func choosingTheSameCardTwiceListsBoth() throws {
        let picking = try Picking()
        // One entry per choice: no reuse between choices.
        picking.model.pickByHand(pebblit)
        picking.model.pickByHand(pebblit)
        #expect(picking.model.recent.count == 2)
        let newest = try #require(picking.model.recent.first), oldest = try #require(picking.model.recent.last)
        #expect(newest.id != oldest.id && newest.byHand && oldest.byHand)
        #expect(newest.card.id == pebblit.id && oldest.card.id == pebblit.id)
    }

    @Test func theChoicesAreLeft() throws {
        let picking = try Picking()
        let eevee = card("sv08.5-074", name: "Eevee")
        picking.model.receive(ScanUpdate(event: .choose([Card(pebblit), eevee]), present: true, stamp: "1"))
        #expect(picking.model.offer == .choices)
        picking.model.pickByHand(fernox)
        #expect(picking.model.offer == .card(picking.result!.scan))
        #expect(picking.result?.card.id == fernox.id && picking.result?.byHand == true)
    }

    @Test func inTradeModeItGoesToTheSideAScanWouldChoose() throws {
        let database = try PortfolioDatabase.inMemory()
        let owned = portfolio(database)
        let trade = Trade(portfolio: owned, now: stepping())
        let model = ScanModel(portfolio: owned, trade: trade, now: stepping())
        model.setTrading(true)
        // We own one Pebblit: it goes to our side, as a scan would, with no saved scan behind it.
        owned.add(Card(pebblit), version: "normal")
        model.pickByHand(pebblit)
        #expect(trade.cards.count == 1)
        let picked = try #require(trade.cards.first)
        #expect(picked.card.id == pebblit.id && picked.side == .ours && picked.stamp == nil && !picked.numberOnly)
        // One we don't own goes to their side.
        model.pickByHand(fernox)
        #expect(trade.cards.count == 2 && trade.cards[0].card.id == fernox.id && trade.cards[0].side == .theirs)
        #expect(trade.cards[0].stamp == nil)
        // The panel shows nothing of it: in trade mode the comparison is the result.
        #expect(model.picked == nil)
    }

    @Test func aLateFrameIsRefusedWhileSearching() throws {
        let picking = try Picking()
        picking.model.receive(ScanUpdate(event: .accept(Card(pebblit), how: .number), present: true, stamp: "1"))
        let before = picking.result
        picking.model.searching = true
        // A late accept behind the open search sheet: refused, so that the pipeline reports the card again.
        #expect(!picking.model.receive(ScanUpdate(event: .accept(Card(fernox), how: .number), present: true, stamp: "2")))
        #expect(picking.result == before)
        #expect(!picking.model.receive(ScanUpdate(event: .choose([Card(fernox)]), present: true, stamp: "2")))
        #expect(picking.result == before)
        // Frames without a decision are let through, and change nothing.
        #expect(picking.model.receive(ScanUpdate(present: true, other: true)))
        #expect(picking.result == before)
        // The sheet is closed: updates work as before.
        picking.model.searching = false
        #expect(picking.model.receive(ScanUpdate(event: .accept(Card(fernox), how: .number), present: true, stamp: "2")))
        #expect(picking.result?.card.id == fernox.id && picking.result?.byHand == false)
    }

    @Test func nothingIsAddedToTheTradeWhileSearching() throws {
        let picking = try TradingPicking()
        picking.model.searching = true
        #expect(!picking.model.receive(picking.accept(Card(pebblit))))
        #expect(picking.trade.cards.isEmpty)
        picking.model.searching = false
        #expect(picking.model.receive(picking.accept(Card(pebblit))))
        #expect(picking.trade.cards.count == 1)
    }

    @Test func choosingTheSameCardTwiceAddsBoth() throws {
        let picking = try TradingPicking()
        // There is no camera that could report the same card twice: every choice adds one.
        picking.model.pickByHand(pebblit)
        picking.model.pickByHand(pebblit)
        #expect(picking.trade.cards.count == 2 && picking.trade.scans == 2)
    }

    @Test func choosingAgainAfterRemovingAddsAgain() throws {
        let picking = try TradingPicking()
        picking.model.pickByHand(pebblit)
        #expect(picking.trade.cards.count == 1)
        picking.clock.time += 1 // past the pause after the change
        let id = try #require(picking.trade.cards.first).id
        #expect(picking.trade.remove(id))
        #expect(picking.trade.cards.isEmpty)
        picking.clock.time += 1
        picking.model.pickByHand(pebblit)
        #expect(picking.trade.cards.count == 1 && picking.trade.scans == 2)
    }

    @Test func aScannedCardChosenByHandWhileStillInViewAddsAgain() throws {
        let picking = try TradingPicking()
        // Scanned: the camera's guard holds it as in view.
        picking.model.receive(picking.accept(Card(pebblit)))
        #expect(picking.trade.cards.count == 1)
        // Put away for longer than Trade.away, but no frame with a card comes back, so the guard still holds it.
        picking.model.receive(ScanUpdate())
        picking.clock.time += 1
        picking.model.receive(ScanUpdate())
        // Another copy of it, chosen by hand: the choice is not the camera reporting the same card twice.
        picking.model.pickByHand(pebblit)
        #expect(picking.trade.cards.count == 2)
    }

    @Test func aChoiceByHandLeavesTheScannedCardsGuardAlone() throws {
        let picking = try TradingPicking()
        picking.model.receive(picking.accept(Card(pebblit)))
        #expect(picking.trade.cards.count == 1)
        // Another card chosen by hand must not overwrite the guard of the scanned one.
        picking.model.pickByHand(fernox)
        #expect(picking.trade.cards.count == 2)
        // The scanned card flickers away and back within Trade.away: it is still the one in view, and is not added again.
        picking.model.receive(ScanUpdate())
        picking.clock.time += Trade.away / 2
        picking.model.receive(picking.accept(Card(pebblit), stamp: "2"))
        #expect(picking.trade.cards.count == 2)
        #expect(picking.trade.cards.filter { $0.card.id == pebblit.id }.count == 1)
        #expect(picking.trade.cards.filter { $0.card.id == fernox.id }.count == 1)
    }

    @Test func theScannerDoesNotAddAHeldCardChosenByHandAgain() async throws {
        let picking = try TradingPicking()
        let pipeline = ScanPipeline()
        let seen = SeenUpdates()
        pipeline.load { nil }
        pipeline.begin { [seen, model = picking.model] update in
            seen.all.append(update)
            seen.returns.append(model.receive(update))
        }
        // A card held up that the scanner cannot decide about.
        let undecided = FrameResult(candidates: [Candidate(card: Card(pebblit), similarity: 0.65)])
        await onQueue(pipeline) { $0.decide(undecided, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
        picking.model.pickByHand(pebblit)
        #expect(picking.trade.cards.count == 1)
        // Still held, and undecided: nothing is added.
        for _ in 0..<3 {
            await onQueue(pipeline) { $0.decide(undecided, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
            #expect(picking.trade.cards.count == 1)
        }
        // The scanner recognises the held card: the choice's guard refuses it, the report is swallowed,
        // and the card is not added a second time.
        let recognised = FrameResult(candidates: [Candidate(card: Card(pebblit), similarity: 0.9)], confirmed: Card(pebblit))
        await onQueue(pipeline) { $0.decide(recognised, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
        #expect(seen.all.last?.event == .accept(Card(pebblit), how: .number))
        #expect(seen.returns.last == true)
        #expect(picking.trade.cards.count == 1)
    }

    @Test func theGuardEndsWhenTheCardHasBeenAway() throws {
        let picking = try TradingPicking()
        picking.model.pickByHand(pebblit)
        #expect(picking.trade.cards.count == 1)
        // The scanner reports the still-held card: the choice's guard refuses it, and the report is swallowed.
        #expect(picking.model.receive(picking.accept(Card(pebblit), stamp: "2")))
        #expect(picking.trade.cards.count == 1)
        // Put away for longer than Trade.away, and seen again: the guard ends, and the card counts as another one.
        picking.model.receive(ScanUpdate())
        picking.clock.time += Trade.away + 1
        picking.model.receive(ScanUpdate(present: true))
        #expect(picking.model.receive(picking.accept(Card(pebblit), stamp: "3")))
        #expect(picking.trade.cards.count == 2)
    }

    @Test func aChoiceByHandIsNeverBlockedByTheGuard() throws {
        let picking = try TradingPicking()
        picking.model.pickByHand(pebblit)
        // The scanner's report of the held card is refused: the guard holds.
        picking.model.receive(picking.accept(Card(pebblit), stamp: "2"))
        #expect(picking.trade.cards.count == 1)
        // A second choice of the same card adds it all the same: the guard stops only the scanner.
        picking.model.pickByHand(pebblit)
        #expect(picking.trade.cards.count == 2 && picking.trade.scans == 2)
    }

    @Test func aFinishedTradeConfirmsNothingForIt() throws {
        let picking = try Picking()
        let trade = Trade(portfolio: picking.owned, now: stepping())
        let model = ScanModel(portfolio: picking.owned, trade: trade, log: picking.log, now: stepping())
        model.setTrading(true)
        model.pickByHand(pebblit)
        #expect(trade.cards.count == 1 && trade.cards[0].stamp == nil)
        // Finishing puts the card in the portfolio, but as no scan's addition: nothing is confirmed.
        #expect(trade.review())
        let plan = try #require(trade.plan)
        #expect(trade.finish(plan))
        #expect(picking.owned.owned(pebblit.id) == ["normal": 1])
        #expect(picking.owned.additions.isEmpty)
        #expect(picking.lines.isEmpty)
    }
}
