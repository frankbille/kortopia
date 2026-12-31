import CardScanner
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

struct HandPickedTests {
    @Test func chosenByHandItBecomesTheResult() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        let result = try #require(picking.result)
        #expect(result.byHand && result.card.id == pebblit.id && result.version == "normal" && !result.numberOnly)
        #expect(picking.model.foundCount == 1)
        // It isn't in the scanned cards.
        #expect(picking.model.recent.isEmpty)
        // "Wrong card" makes no sense for a card the user chose: it does nothing.
        picking.model.reject()
        #expect(picking.result != nil && picking.model.rejected == nil)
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
        #expect(picking.model.recent.isEmpty && picking.lines.isEmpty)
    }

    @Test func anotherCardReplacesItAsUsual() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        // As for a scanned card: another card in view twice takes the panel over.
        picking.model.receive(ScanUpdate(present: true, other: true))
        #expect(picking.result != nil)
        picking.model.receive(ScanUpdate(present: true, other: true))
        #expect(picking.result == nil)
    }

    @Test func aScannerReportAfterwardsMakesARealScan() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        picking.model.discard()
        #expect(picking.result == nil)
        // The camera sees the same card now: a real scan of its own, with its frame, in the scanned cards.
        picking.model.receive(ScanUpdate(event: .accept(Card(pebblit), how: .number), present: true, stamp: "99"))
        let result = try #require(picking.result)
        #expect(!result.byHand && result.card.id == pebblit.id)
        #expect(picking.model.recent.count == 1 && picking.model.recent[0].stamp == "99")
    }

    @Test func discardingItGoesBackToScanning() throws {
        let picking = try Picking()
        picking.model.pickByHand(pebblit)
        picking.model.add()
        // The X on the panel: back to scanning. What was added stays, and no scan is behind any of it.
        picking.model.discard()
        #expect(picking.model.state == .idle)
        #expect(picking.result == nil)
        #expect(picking.model.recent.isEmpty)
        #expect(picking.owned.owned(pebblit.id) == ["normal": 1])
        #expect(picking.lines.isEmpty)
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
