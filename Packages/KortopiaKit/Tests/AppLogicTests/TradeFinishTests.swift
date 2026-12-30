import CardScanner
import Foundation
import GRDB
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee"), heracross = card("sv01-002", name: "Heracross", versions: ["holo"])
private let prices = [pineco.id: [euro(10)], eevee.id: [euro(3)], heracross.id: [euro(1, "holo")]]

private extension Trading {
    /// Ours: the newer of two Pinecos. Theirs: an Eevee. The overview is open, and the pause is over.
    static func set(database: PortfolioDatabase? = nil) throws -> (trading: Trading, stays: String, goes: String) {
        let trading = try Trading(prices: prices, database: database)
        let stays = trading.own(pineco, "normal", "good"), goes = trading.own(pineco, "normal", "good")
        trading.scan(pineco)
        trading.scan(eevee)
        #expect(trading.trade.review())
        trading.wait()
        return (trading, stays, goes)
    }

    var copies: [String] { owned.entries.flatMap { $0.copies.map(\.id) } }
    var queue: [String] {
        get throws { try database.db.read { try Row.fetchAll($0, sql: "SELECT * FROM change ORDER BY place").map { "\($0)" } } }
    }

    @discardableResult
    func finish() -> Bool { trade.plan.map(trade.finish) ?? false }
}

struct TradeFinishing {
    @Test func theCardsChangePlacesAndTheTotalsFollow() throws {
        let (trading, stays, goes) = try Trading.set()
        var changes = 0
        trading.owned.changed = { changes += 1 }
        let shown = try #require(trading.trade.plan)
        #expect(shown.taking.map(\.id) == [goes] && shown.theirs.map(\.card.id) == [eevee.id])
        #expect(trading.owned.totals == .init(value: 15, cards: 2, unpriced: 0))
        #expect(trading.trade.finish(shown))
        #expect(changes == 1 && !trading.owned.saveFailed)
        #expect(trading.trade.cards.isEmpty && trading.trade.plan == nil && !trading.trade.planChanged && trading.trade.reviewing)
        #expect(trading.trade.finished?.plan == shown && trading.trade.finished?.trade.removedCopies == [goes])
        #expect(trading.trade.lastRemoval == nil && trading.trade.latest == nil)
        #expect(trading.copies.count == 2 && trading.copies.contains(stays) && !trading.copies.contains(goes))
        #expect(trading.owned.owned(eevee.id) == ["normal": 1])
        #expect(trading.owned.totals == .init(value: 10.5, cards: 2, unpriced: 0))
        #expect(try trading.database.entries() == trading.owned.entries && trading.database.tradeCards().isEmpty)
        trading.trade.closeReview()
        #expect(!trading.trade.reviewing && !trading.trade.covered && trading.trade.finished != nil)
    }

    @Test func theOverviewNeedsCardsAndAMoment() throws {
        let trading = try Trading()
        #expect(!trading.trade.review() && !trading.trade.reviewing)
        trading.wait()
        trading.trade.scanned(pineco)
        #expect(!trading.trade.review() && trading.trade.plan == nil)
        trading.wait(0.5)
        #expect(trading.trade.review() && trading.trade.covered && !trading.trade.planChanged)
        // A tap that was meant for the button before.
        let shown = try #require(trading.trade.plan)
        #expect(!trading.trade.finish(shown))
        trading.wait(0.5)
        #expect(trading.trade.finish(shown))
    }

    @Test func nothingIsDoneWhenNothingWouldChange() async throws {
        let trading = try Trading()
        try trading.database.pretendSent()
        await trading.owned.reload()
        trading.scan(pineco)
        trading.trade.move(trading.top.id)
        trading.wait()
        #expect(trading.trade.review())
        trading.wait()
        #expect(!trading.trade.waiting)
        #expect(trading.trade.plan?.changesNothing == true && !trading.finish())
        #expect(trading.trade.cards.count == 1)
    }

    @Test func aMissingCardWaitsForThePortfolioToCome() async throws {
        let trading = try Trading()
        trading.scan(pineco)
        trading.scan(eevee)
        trading.trade.move(trading.top.id)
        trading.wait()
        trading.trade.review()
        trading.wait()
        #expect(trading.trade.plan?.missing == 1 && trading.trade.waiting && !trading.finish())
        #expect(trading.trade.cards.count == 2 && trading.owned.entries.isEmpty)
        try trading.database.pretendSent()
        await trading.owned.reload()
        #expect(!trading.trade.waiting && trading.finish())
        #expect(trading.copies.count == 1 && trading.trade.cards.isEmpty)
    }

    @Test func aPortfolioThatHasNotComeDoesNotHoldBackWhatIsAllThere() throws {
        let (trading, _, _) = try Trading.set()
        #expect(!trading.owned.complete && !trading.trade.waiting && trading.finish())
    }

    enum Meanwhile: CaseIterable { case gone, changed }

    @Test(arguments: Meanwhile.allCases, [false, true])
    func aSyncWhileTheOverviewIsOpen(_ what: Meanwhile, read: Bool) async throws {
        let (trading, stays, goes) = try Trading.set()
        let shown = try #require(trading.trade.plan)
        switch what {
        case .gone: try trading.database.remove([goes])
        case .changed: try trading.database.change([goes], condition: "poor")
        }
        // Without the read, the database is ahead of what is shown.
        if read {
            await trading.owned.reload()
            #expect(trading.trade.planChanged && trading.trade.plan != shown)
            trading.wait()
        }
        #expect(!trading.trade.finish(shown))
        #expect(trading.trade.planChanged && trading.trade.plan != shown && trading.trade.reviewing && !trading.owned.saveFailed)
        #expect(trading.trade.cards.count == 2 && trading.trade.finished == nil)
        #expect(try trading.database.tradeCards() == trading.trade.cards && trading.database.entries() == trading.owned.entries)
        // Without its copy the card takes the other one like it. A copy that was changed is still the one that is meant, as it is now.
        let meant = what == .gone ? stays : goes
        #expect(trading.trade.plan?.taking.map(\.id) == [meant])
        #expect(trading.trade.plan?.taking.map(\.condition) == [what == .gone ? "good" : "poor"])
        // Only when the plan changed under the tap itself is there a pause now.
        if !read {
            #expect(!trading.finish())
            trading.wait()
        }
        #expect(trading.finish())
        #expect(!trading.copies.contains(meant))
        if what == .changed { #expect(trading.copies.contains(stays)) }
    }

    @Test func aCopyThatComesMakesTheOverviewAnother() async throws {
        let trading = try Trading()
        try trading.database.pretendSent()
        await trading.owned.reload()
        trading.scan(pineco)
        trading.trade.move(trading.top.id)
        trading.wait()
        trading.trade.review()
        trading.wait()
        let shown = try #require(trading.trade.plan)
        #expect(shown.missing == 1)
        try trading.database.add(SavedCard(pineco), version: "normal")
        await trading.owned.reload()
        #expect(trading.trade.planChanged && trading.trade.plan?.missing == 0)
        #expect(!trading.finish())
        trading.wait()
        #expect(!trading.trade.finish(shown))
        #expect(trading.copies.count == 1)
        #expect(trading.finish() && trading.copies.isEmpty)
    }

    /// A card keeps meaning a copy that has gone. It comes back, changed, and isn't read before the trade is done.
    @Test func followingACopyNeverBringsTheComparisonBack() async throws {
        let (trading, stays, goes) = try Trading.set()
        try trading.database.remove([goes])
        await trading.owned.reload()
        trading.wait()
        #expect(trading.trade.cards.contains { $0.copy == goes } && trading.trade.plan?.taking.map(\.id) == [stays])
        let back = PortfolioAnswer.Copy(id: goes, card: SavedCard(pineco), version: "normal", condition: "poor", addedAt: 1)
        try await trading.database.db.write { try PortfolioDatabase.save($0, back, onServer: true, round: 1) }
        #expect(trading.finish())
        #expect(trading.copies.contains(goes) && !trading.copies.contains(stays))
        #expect(try trading.trade.cards.isEmpty && trading.database.tradeCards().isEmpty)
        trading.wait()
        #expect(trading.trade.undoFinished() && !trading.owned.saveFailed)
    }

    @Test func aPlanThatWasNotShownIsRefused() throws {
        let (trading, _, _) = try Trading.set()
        let shown = try #require(trading.trade.plan)
        trading.trade.setCondition("poor", of: trading.top.id)
        #expect(!trading.trade.finish(shown))
        #expect(trading.trade.planChanged && trading.trade.plan != shown && trading.copies.count == 2)
    }

    @Test func aTradeThatCannotBeSavedChangesNothing() throws {
        let (trading, _, _) = try Trading.set()
        try trading.database.db.write { try $0.execute(sql: "CREATE TRIGGER broken BEFORE DELETE ON tradeCard BEGIN SELECT RAISE(ABORT, 'broken'); END") }
        let cards = trading.trade.cards, entries = trading.owned.entries, queue = try trading.queue, plan = trading.trade.plan
        #expect(!trading.finish())
        #expect(trading.owned.saveFailed && trading.trade.reviewing && !trading.trade.planChanged && trading.trade.finished == nil)
        #expect(trading.trade.cards == cards && trading.trade.plan == plan && trading.owned.entries == entries)
        #expect(try trading.database.entries() == entries && trading.queue == queue && trading.database.tradeCards() == cards)
    }

    @Test func clearingAndTurningOffCloseTheOverview() throws {
        let (trading, _, _) = try Trading.set()
        trading.trade.clear()
        #expect(!trading.trade.reviewing && trading.trade.plan == nil && trading.trade.lastRemoval?.count == 2)
        trading.wait()
        trading.trade.undoRemoval()
        trading.wait()
        trading.trade.review()
        trading.trade.turnOff()
        #expect(!trading.trade.reviewing && trading.trade.plan == nil && trading.copies.count == 2)
    }

    @Test func fiftyCardsOnEachSide() throws {
        let trading = try Trading()
        for _ in 0..<50 { trading.own(pineco) }
        for card in [pineco, eevee] {
            for _ in 0..<50 {
                trading.scan(card)
                trading.away(1)
            }
        }
        #expect(trading.trade.review())
        trading.wait()
        #expect(trading.trade.plan?.outRows.map(\.count) == [50] && trading.trade.plan?.inRows.map(\.count) == [50])
        #expect(trading.finish())
        #expect(trading.owned.entries.map(\.card.id) == [eevee.id] && trading.owned.entries[0].quantity == 50)
        trading.wait()
        #expect(trading.trade.undoFinished())
        #expect(trading.owned.entries.map(\.card.id) == [pineco.id] && trading.owned.entries[0].quantity == 50)
        #expect(trading.trade.cards.count == 100)
    }

    @Test func withoutADatabaseNothingIsDone() throws {
        let owned = Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged }
        let trade = Trade(portfolio: owned, now: stepping())
        trade.turnOn()
        trade.scanned(pineco)
        #expect(trade.review())
        #expect(!trade.finish(try #require(trade.plan)))
        #expect(owned.saveFailed && trade.cards.count == 1 && trade.reviewing && trade.finished == nil)
    }
}

struct TradeUndoing {
    @Test func theComparisonAndThePortfolioAreAsBefore() throws {
        let (trading, _, _) = try Trading.set()
        let cards = trading.trade.cards, entries = trading.owned.entries, totals = trading.owned.totals
        #expect(trading.finish())
        // The pause.
        #expect(!trading.trade.undoFinished())
        trading.wait()
        #expect(trading.trade.undoFinished())
        #expect(trading.trade.cards == cards && trading.owned.entries == entries && trading.owned.totals == totals)
        #expect(try trading.database.tradeCards() == cards && trading.database.entries() == entries)
        #expect(trading.trade.finished == nil && !trading.trade.reviewing && trading.trade.plan == nil && !trading.owned.saveFailed)
        trading.wait()
        #expect(!trading.trade.undoFinished())
        // And once more.
        trading.trade.review()
        trading.wait()
        #expect(trading.finish())
        trading.wait()
        #expect(trading.trade.undoFinished() && trading.owned.entries == entries && trading.trade.cards == cards)
    }

    @Test func aNewScanEndsIt() throws {
        let (trading, _, goes) = try Trading.set()
        trading.finish()
        trading.scan(heracross)
        #expect(trading.trade.finished == nil && !trading.trade.reviewing)
        #expect(!trading.trade.undoFinished())
        #expect(trading.trade.cards.map(\.card.id) == [heracross.id] && !trading.copies.contains(goes))
    }

    @Test func aCardThatWasHeldStillIsNotScannedAndKeepsTheUndo() throws {
        let (trading, _, _) = try Trading.set()
        trading.finish()
        #expect(!trading.scan(eevee) && trading.trade.finished != nil)
    }

    @Test func aFailedUndoKeepsEverything() throws {
        let (trading, _, _) = try Trading.set()
        trading.finish()
        trading.wait()
        try trading.database.db.write { try $0.execute(sql: "CREATE TRIGGER broken BEFORE INSERT ON tradeCard BEGIN SELECT RAISE(ABORT, 'broken'); END") }
        let entries = trading.owned.entries, queue = try trading.queue
        #expect(!trading.trade.undoFinished())
        #expect(trading.owned.saveFailed && trading.trade.finished != nil && trading.trade.reviewing && trading.trade.cards.isEmpty)
        #expect(try trading.owned.entries == entries && trading.database.entries() == entries && trading.queue == queue)
    }

    @Test func theCardFollowsItsCopyAgainAfterwards() async throws {
        let (trading, _, goes) = try Trading.set()
        trading.finish()
        trading.wait()
        #expect(trading.trade.undoFinished())
        try trading.database.change([goes], condition: "poor")
        await trading.owned.reload()
        #expect(trading.trade.cards.first { $0.copy == goes }?.condition == "poor")
    }

    @Test func theScannedCardsHaveTheirAdditionsBackInTheirOldPlace() throws {
        let trading = try Trading(prices: prices)
        let first = UUID(), second = UUID(), third = UUID()
        trading.owned.add(pineco, version: "normal", scan: first)
        trading.owned.add(eevee, version: "normal", scan: second)
        let before = trading.owned.additions
        trading.scan(pineco)
        trading.trade.review()
        trading.wait()
        #expect(trading.finish())
        #expect(trading.owned.additions == [before[1]] && trading.owned.added(from: first).isEmpty)
        // Scanned in the normal scanner meanwhile.
        trading.owned.add(heracross, version: "holo", scan: third)
        trading.wait()
        #expect(trading.trade.undoFinished())
        #expect(trading.owned.additions.map(\.scan) == [first, second, third])
        #expect(Array(trading.owned.additions.prefix(2)) == before)
        #expect(trading.owned.undo(scan: first, version: "normal") && trading.owned.owned(pineco.id).isEmpty)
    }

    @Test func nothingIsScannedBehindTheOverviewOrWhatWasDone() throws {
        let clock = TradeClock(), owned = portfolio()
        let model = ScanModel(portfolio: owned, now: { [clock] in clock.time })
        model.setTrading(true)
        let accept = { (card: Card) in ScanUpdate(event: .accept(card, how: .number), present: true, stamp: "1") }
        model.receive(accept(pineco))
        clock.time += 1
        #expect(model.trade.review())
        #expect(!model.receive(accept(eevee)) && model.trade.cards.count == 1)
        clock.time += 1
        #expect(model.trade.finish(try #require(model.trade.plan)))
        #expect(!model.receive(accept(eevee)) && model.trade.cards.isEmpty && model.trade.finished != nil)
        model.trade.closeReview()
        #expect(model.receive(accept(eevee)))
        #expect(model.trade.cards.count == 1 && model.trade.finished == nil)
    }
}
