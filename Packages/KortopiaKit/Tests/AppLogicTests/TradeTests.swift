import CardScanner
import Foundation
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee"), heracross = card("sv01-002", name: "Heracross", versions: ["holo"])

/// The server's shares.
private let usual = ["mint": 100, "near-mint": 100, "excellent": 90, "good": 75, "light-played": 55, "played": 40, "poor": 30]

final class TradeClock { var time = Date(timeIntervalSince1970: 1000) }

/// Time that passes only when a test says so.
final class Naps {
    private var sleeping: [AsyncStream<Void>.Continuation] = []
    private(set) var asked: [Duration] = []

    func sleep(_ time: Duration) async throws {
        let (wake, continuation) = AsyncStream<Void>.makeStream()
        sleeping.append(continuation)
        asked.append(time)
        for await _ in wake { return }
        throw CancellationError()
    }

    /// The time is up, for all who wait.
    func wake() {
        sleeping.forEach { $0.yield() }
        sleeping = []
    }

    /// Until what runs beside the test has come this far.
    func until(_ done: () -> Bool) async {
        for _ in 0..<2000 where !done() { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(done())
    }
}

/// Trade mode with a portfolio and a clock of its own. A second passes before each scan, so that nothing waits for the pause.
struct Trading {
    let clock = TradeClock()
    let database: PortfolioDatabase
    let catalog: Catalog
    let owned: Portfolio
    let trade: Trade

    /// - Parameter naps: ends the time of the undo. Without it the time is never up.
    init(prices: [String: [VersionPrice]] = [:], database: PortfolioDatabase? = nil, naps: Naps? = nil) throws {
        let database = try database ?? .inMemory()
        try database.db.write { _ = try PortfolioDatabase.save($0, ConditionShares(usual)) }
        self.database = database
        catalog = try AppLogicTests.catalog(prices: prices)
        owned = portfolio(database, catalog: catalog)
        trade = Trade(portfolio: owned, now: { [clock] in clock.time }) { time in
            if let naps { try await naps.sleep(time) } else { try await Task.sleep(for: .seconds(3600)) }
        }
        trade.turnOn()
    }

    func wait(_ seconds: TimeInterval = 1) { clock.time += seconds }

    @discardableResult
    func scan(_ card: Card, version: String? = nil) -> Bool {
        wait()
        let added = trade.scanned(card, version: version)
        wait()
        return added
    }

    /// The card leaves the camera for this long, and comes back.
    func away(_ seconds: TimeInterval) {
        trade.look(present: false)
        wait(seconds)
        trade.look(present: true)
    }

    /// One more copy, in this condition. The newest.
    @discardableResult
    func own(_ card: Card, _ version: String = "normal", _ condition: String = "") -> String {
        owned.add(card, version: version)
        let entry = owned.entry(.init(cardID: card.id, version: version))!
        let copy = entry.copies[0]
        owned.setCondition(condition, of: [copy], in: entry)
        return copy.id
    }

    var sides: [TradeCard.Side] { trade.cards.map(\.side) }
    var top: TradeCard { trade.cards[0] }
}

struct TradeScanning {
    @Test func oneCopyAndTwoScansGiveOneOnEachSide() throws {
        let trading = try Trading()
        let copy = trading.own(pineco)
        #expect(trading.scan(pineco))
        #expect(trading.top.side == .ours && trading.top.copy == copy && trading.top.version == "normal")
        trading.away(1)
        #expect(trading.scan(pineco))
        #expect(trading.sides == [.theirs, .ours])
        #expect(trading.top.copy == nil && trading.top.version == "normal" && trading.top.condition == "")
        #expect(trading.trade.scans == 2)
        #expect(trading.trade.latest == trading.top)
    }

    @Test func aCardOwnedInTwoVersionsCountsItsCopies() throws {
        let trading = try Trading()
        trading.own(pineco)
        trading.own(pineco, "reverse")
        for _ in 0..<3 {
            trading.scan(pineco)
            trading.away(1)
        }
        #expect(trading.sides == [.theirs, .ours, .ours])
        #expect(Set(trading.trade.cards.compactMap(\.copy)).count == 2)
    }

    @Test func theSecondScanFollowsWhatWasMovedRemovedOrChanged() throws {
        let trading = try Trading()
        trading.own(pineco)
        trading.scan(pineco)
        trading.trade.move(trading.top.id)
        trading.away(1)
        trading.scan(pineco)
        #expect(trading.sides == [.ours, .theirs])
        trading.wait()
        trading.trade.remove(trading.top.id)
        trading.away(1)
        trading.scan(pineco)
        #expect(trading.top.side == .ours)
        // Another version than the one we own: still ours by the count, without a copy.
        trading.trade.setVersion("reverse", of: trading.top.id)
        #expect(trading.top.copy == nil)
        trading.away(1)
        trading.scan(pineco)
        #expect(trading.top.side == .theirs)
    }

    @Test func nothingThatIsPlacedMovesWithThePortfolio() throws {
        let trading = try Trading()
        trading.scan(pineco)
        trading.own(pineco)
        #expect(trading.trade.comparison.theirs.rows.count == 1 && trading.trade.comparison.ours.rows.isEmpty)
        trading.away(1)
        trading.scan(pineco)
        let entry = try #require(trading.owned.entries.first)
        trading.owned.remove(entry)
        #expect(trading.trade.comparison.ours.rows.count == 1 && trading.trade.comparison.theirs.rows.count == 1)
    }

    @Test func aCardHeldStillIsAddedOnceUntilItHasBeenAway() throws {
        let trading = try Trading()
        #expect(trading.scan(pineco))
        #expect(!trading.scan(pineco))
        trading.away(0.7)
        #expect(!trading.scan(pineco))
        // Two short gaps don't add up.
        trading.away(0.4)
        trading.away(0.4)
        #expect(!trading.scan(pineco))
        trading.away(0.81)
        #expect(trading.scan(pineco))
        #expect(trading.trade.cards.count == 2 && trading.trade.scans == 2)
    }

    @Test func twoCardsInTurnAreAddedEachTime() throws {
        let trading = try Trading()
        #expect(trading.scan(pineco) && trading.scan(eevee) && trading.scan(pineco))
        #expect(trading.trade.cards.map(\.card.id) == [pineco.id, eevee.id, pineco.id])
    }

    @Test func removingTheCardThatIsHeldDoesNotAddItAgain() throws {
        let trading = try Trading()
        trading.scan(pineco)
        trading.trade.remove(trading.top.id)
        #expect(!trading.scan(pineco))
        #expect(trading.trade.cards.isEmpty && trading.trade.latest == nil)
        trading.trade.clear()
        #expect(!trading.scan(pineco))
    }

    @Test func turningOffKeepsTheCards() throws {
        let trading = try Trading()
        trading.scan(pineco)
        trading.trade.opened = trading.top.id
        trading.trade.list = .theirs
        #expect(trading.trade.covered)
        trading.trade.turnOff()
        #expect(!trading.trade.isOn && !trading.trade.covered && trading.trade.cards.count == 1)
    }
}

struct TradeUndoTime {
    /// Two cards, the latest removed, and its time has begun.
    private func removed() async throws -> (Trading, Naps) {
        let naps = Naps(), trading = try Trading(naps: naps)
        trading.scan(pineco)
        trading.scan(eevee)
        trading.trade.remove(trading.top.id)
        await naps.until { naps.asked.count == 1 }
        return (trading, naps)
    }

    @Test func goesByItselfAndATapThatWasOnItsWayDoesNothing() async throws {
        let (trading, naps) = try await removed()
        trading.wait()
        #expect(naps.asked == [Trade.undoTime] && trading.trade.lastRemoval != nil)
        naps.wake()
        await naps.until { trading.trade.lastRemoval == nil }
        let id = trading.top.id
        #expect(!trading.trade.undoRemoval() && !trading.trade.move(id) && !trading.trade.remove(id) && !trading.trade.open(id))
        #expect(!trading.trade.review())
        #expect(trading.trade.cards.map(\.card.id) == [pineco.id])
        trading.wait(ScanModel.pause)
        #expect(trading.trade.move(id))
    }

    @Test func beginsAnewWithAnotherRemovalAndAfterAnUndo() async throws {
        let (trading, naps) = try await removed()
        trading.wait()
        trading.trade.remove(trading.top.id)
        await naps.until { naps.asked.count == 2 }
        trading.wait()
        #expect(trading.trade.undoRemoval())
        await naps.until { naps.asked.count == 3 }
        #expect(trading.trade.lastRemoval?.map(\.card.id) == [eevee.id])
        naps.wake()
        await naps.until { trading.trade.lastRemoval == nil }
        #expect(!trading.trade.undoRemoval() && naps.asked.count == 3)
    }

    @Test func staysAsLongAsItIsAskedTo() async throws {
        let (trading, naps) = try await removed()
        var stays = true
        trading.trade.undoStays = { stays }
        naps.wake()
        await naps.until { naps.asked.count == 2 }
        #expect(trading.trade.lastRemoval != nil)
        stays = false
        naps.wake()
        await naps.until { trading.trade.lastRemoval == nil }
    }

    @Test func isGoneAfterTradeModeWasClosed() async throws {
        let (trading, _) = try await removed()
        trading.trade.turnOff()
        trading.trade.turnOn()
        trading.wait()
        #expect(trading.trade.lastRemoval == nil && !trading.trade.undoRemoval() && trading.trade.cards.count == 1)
    }

    @Test func isGoneAfterAScan() async throws {
        let (trading, _) = try await removed()
        trading.scan(heracross)
        #expect(trading.trade.lastRemoval == nil && !trading.trade.undoRemoval())
    }

    @Test func comesAlsoAfterAllAreRemovedAtOnce() async throws {
        let naps = Naps(), trading = try Trading(naps: naps)
        trading.scan(pineco)
        trading.trade.clear()
        await naps.until { naps.asked.count == 1 }
        naps.wake()
        await naps.until { trading.trade.lastRemoval == nil }
    }

    @Test func leavesTheUndoOfAFinishedTrade() async throws {
        let naps = Naps(), trading = try Trading(naps: naps)
        try trading.database.pretendSent()
        await trading.owned.reload()
        trading.scan(pineco)
        trading.scan(eevee)
        trading.trade.remove(trading.top.id)
        await naps.until { naps.asked.count == 1 }
        trading.wait()
        #expect(trading.trade.review())
        trading.wait()
        #expect(trading.trade.finish(try #require(trading.trade.plan)))
        naps.wake()
        trading.trade.turnOff()
        trading.trade.turnOn()
        trading.wait()
        #expect(trading.trade.finished != nil && trading.trade.undoFinished() && trading.trade.cards.count == 1)
    }
}

struct TradeCancelling {
    @Test func leavesNoCardsNoUndoAndTheModeOff() async throws {
        let trading = try Trading()
        trading.own(pineco)
        trading.scan(pineco)
        trading.scan(eevee)
        trading.scan(heracross)
        trading.trade.remove(trading.top.id)
        trading.trade.list = .theirs
        trading.trade.opened = trading.top.id
        trading.trade.cancel()
        #expect(!trading.trade.isOn && !trading.trade.covered && trading.trade.cards.isEmpty)
        #expect(trading.trade.lastRemoval == nil && trading.trade.latest == nil && trading.trade.finished == nil)
        #expect(try trading.database.tradeCards().isEmpty)
        let again = Trade(portfolio: portfolio(trading.database))
        again.load()
        #expect(again.cards.isEmpty)
        // The portfolio isn't changed.
        #expect(trading.owned.owned(pineco.id) == ["normal": 1])
        trading.trade.turnOn()
        trading.wait()
        #expect(!trading.trade.undoRemoval())
        // The card that was held last.
        #expect(trading.scan(heracross))
    }

    @Test func theCardInViewThenCountsAsWhenNotTrading() throws {
        let trading = try Trading()
        var restarts = 0
        let model = ScanModel(portfolio: trading.owned, trade: trading.trade, restart: { restarts += 1 })
        trading.scan(pineco)
        model.cancelTrade()
        #expect(!trading.trade.isOn && trading.trade.cards.isEmpty && restarts == 1 && model.state == .idle)
        model.receive(ScanUpdate(event: .accept(pineco, how: .number), present: true))
        guard case .found = model.state else { Issue.record("not found"); return }
        // Only in trade mode.
        model.cancelTrade()
        guard case .found = model.state else { Issue.record("gone"); return }
    }
}

struct TradeCopies {
    @Test func theVersionWithMostCopiesThenTheConditionWithMost() throws {
        let trading = try Trading()
        trading.own(pineco, "reverse", "good")
        trading.own(pineco, "normal", "played")
        let meant = trading.own(pineco, "normal", "good")
        trading.own(pineco, "normal", "good")
        trading.own(pineco, "normal", "played")
        trading.own(pineco, "normal", "good")
        let newest = trading.owned.entry(.init(cardID: pineco.id, version: "normal"))!.copies[0].id
        trading.scan(pineco)
        #expect(trading.top.version == "normal" && trading.top.condition == "good" && trading.top.copy == newest)
        #expect(trading.top.copy != meant)
    }

    @Test func ofAsManyTheNewest() throws {
        let trading = try Trading()
        trading.own(pineco, "normal", "good")
        let reverse = trading.own(pineco, "reverse", "poor")
        trading.scan(pineco)
        #expect(trading.top.version == "reverse" && trading.top.copy == reverse && trading.top.condition == "poor")
    }

    @Test func aCopyIsMeantOnlyOnce() throws {
        let trading = try Trading()
        let good = trading.own(pineco, "normal", "good"), played = trading.own(pineco, "normal", "played")
        trading.scan(pineco)
        trading.away(1)
        trading.scan(pineco)
        #expect(trading.trade.cards.map(\.copy) == [good, played])
        #expect(trading.trade.cards.map(\.condition) == ["good", "played"])
    }

    @Test func whatWasChosenNarrowsItDownAndStaysWhenMoved() throws {
        let trading = try Trading()
        let poor = trading.own(pineco, "reverse", "poor")
        trading.own(pineco, "normal", "good")
        trading.own(pineco, "normal", "good")
        trading.scan(pineco, version: "reverse")
        #expect(trading.top.copy == poor && trading.top.versionChosen && !trading.top.conditionChosen && trading.top.condition == "poor")
        let id = trading.top.id
        trading.trade.setCondition("", of: id)
        #expect(trading.top.condition == "" && trading.top.copy == nil && trading.top.version == "reverse")
        trading.wait()
        trading.trade.move(id)
        #expect(trading.top.side == .theirs && trading.top.version == "reverse" && trading.top.condition == "")
        trading.wait()
        trading.trade.move(id)
        #expect(trading.top.side == .ours && trading.top.copy == nil && trading.top.conditionChosen)
    }

    @Test func whatWasGuessedIsGuessedAnew() throws {
        let trading = try Trading()
        let copy = trading.own(pineco, "reverse", "good")
        trading.scan(pineco)
        let id = trading.top.id
        trading.trade.move(id)
        // The pause: nothing has moved.
        #expect(!trading.trade.move(id))
        trading.wait()
        trading.trade.move(id)
        #expect(trading.top.copy == copy && trading.top.version == "reverse" && trading.top.condition == "good")
        trading.wait()
        trading.trade.move(id)
        #expect(trading.top.version == "normal" && trading.top.condition == "" && trading.top.copy == nil)
    }

    @Test func aChosenConditionMeansTheVersionOnTheScreen() throws {
        let trading = try Trading()
        trading.own(pineco, "reverse", "good")
        trading.scan(pineco)
        trading.trade.setCondition("poor", of: trading.top.id)
        #expect(trading.top.version == "reverse" && trading.top.versionChosen && trading.top.copy == nil && trading.top.place == 1)
    }

    @Test func followsItsCopyAndKeepsItWhenTheCopyIsGone() throws {
        let trading = try Trading(prices: [pineco.id: [euro(10), euro(20, "reverse")]])
        trading.own(pineco)
        trading.scan(pineco)
        let entry = try #require(trading.owned.entries.first)
        let other = try #require(trading.owned.changeVersion(of: entry, to: "reverse"))
        trading.owned.setCondition("good", of: other.copies, in: other)
        let row = try #require(trading.trade.row(trading.top.id))
        #expect(row.card.version == "reverse" && row.card.condition == "good" && row.card.side == .ours)
        #expect(row.worth == trading.owned.worth(of: trading.owned.entries[0]))
        #expect(trading.trade.latest == row.card && trading.trade.comparison.ours.rows == [row])
        trading.owned.remove(trading.owned.entries[0])
        let gone = try #require(trading.trade.row(trading.top.id))
        #expect(gone.card.version == "reverse" && gone.card.condition == "good" && gone.card.side == .ours && gone.worth?.cents == 1500)
    }

    @Test func followsItsCopyThroughASyncAlsoWhileRemoved() async throws {
        let trading = try Trading(prices: [pineco.id: [euro(10)]])
        let copy = trading.own(pineco, "normal", "played")
        trading.scan(pineco)
        let id = trading.top.id
        trading.trade.remove(id)
        trading.wait()
        // Straight to the database, as a sync does.
        try trading.database.change([copy], condition: "excellent")
        await trading.owned.reload()
        trading.trade.undoRemoval()
        #expect(trading.trade.row(id)?.card.condition == "excellent" && trading.trade.row(id)?.worth?.cents == 900)
        try trading.database.change([copy], condition: "good")
        await trading.owned.reload()
        #expect(trading.trade.comparison.ours.cents == 750)
        #expect(try trading.database.tradeCards() == trading.trade.cards)
        try trading.database.remove([copy])
        await trading.owned.reload()
        #expect(trading.owned.entries.isEmpty && trading.top.condition == "good" && trading.trade.comparison.ours.cents == 750)
    }
}

struct TradeWorth {
    @Test(arguments: ["", "mint", "near-mint", "excellent", "good", "light-played", "played", "poor", "psa-10"])
    func worthWhatItIsInThePortfolio(_ condition: String) throws {
        let trading = try Trading(prices: [pineco.id: [euro(12.55)]])
        trading.own(pineco, "normal", condition)
        trading.scan(pineco)
        let worth = try #require(trading.owned.worth(of: trading.owned.entries[0]))
        #expect(trading.trade.comparison.ours.cents == worth.cents)
        #expect(trading.trade.comparison.ours.rows[0].worth == worth)
    }

    @Test func sumsLeaveOutWhatHasNoPrice() throws {
        let trading = try Trading(prices: [pineco.id: [euro(2)], eevee.id: [euro(nil, low: 4)]])
        trading.own(eevee, "normal", "poor")
        trading.scan(pineco)
        trading.scan(eevee)
        trading.scan(heracross)
        let comparison = trading.trade.comparison
        #expect(comparison[.theirs].cents == 200 && comparison.theirs.unpriced == 1)
        #expect(comparison[.ours].cents == 400 && comparison.ours.unpriced == 0)
        // The lowest offer is what the cheapest costs already.
        #expect(comparison.ours.rows[0].worth == Portfolio.Worth(cents: 400, calculated: false))
        #expect(comparison.theirs.rows.map(\.known) == [true, true])
    }

    @Test func pricesThatHaveNotCome() {
        let trade = Trade(portfolio: portfolio())
        trade.scanned(pineco)
        #expect(trade.comparison.theirs.rows.map(\.known) == [false])
        #expect(trade.comparison.theirs.unpriced == 1 && trade.comparison.theirs.cents == 0)
    }

    @Test func otherSharesCountAtOnce() async throws {
        let trading = try Trading(prices: [pineco.id: [euro(10)]])
        trading.own(pineco, "normal", "good")
        trading.scan(pineco)
        #expect(trading.trade.comparison.ours.cents == 750)
        try await trading.database.db.write { _ = try PortfolioDatabase.save($0, ConditionShares(["good": 50])) }
        await trading.owned.reload()
        #expect(trading.trade.comparison.ours.cents == 500)
    }

    @Test func bothSidesHavePricesOfTheSameDay() throws {
        let trading = try Trading()
        func store(_ card: Card, _ eur: Double, day: String) throws {
            try trading.catalog.store(CardPrices(cardID: card.id, day: day, prices: [euro(eur)]))
        }
        try store(pineco, 1, day: "2030-01-01")
        try store(eevee, 2, day: "2030-01-01")
        trading.scan(pineco)
        try store(pineco, 3, day: "2030-01-02")
        try store(eevee, 4, day: "2030-01-02")
        trading.scan(eevee)
        #expect(trading.trade.comparison.theirs.cents == 700)
        #expect(trading.owned.prices.day == Day("2030-01-02"))
    }

    @Test func aCardReadAloneLeavesTheRestAlone() throws {
        let catalog = try AppLogicTests.catalog(prices: [:])
        let book = PriceBook(catalog: catalog)
        try catalog.store(CardPrices(cardID: pineco.id, day: "2030-01-01", prices: [euro(1)]))
        book.load([pineco.id])
        try catalog.store(CardPrices(cardID: pineco.id, day: "2030-01-02", prices: [euro(2)]))
        try catalog.store(CardPrices(cardID: eevee.id, day: "2030-01-02", prices: [euro(3)]))
        book.load([eevee.id])
        #expect(book[pineco.id]?.prices == [euro(1)] && book.day == Day("2030-01-01"))
    }
}

struct TradeRemoving {
    @Test func removalsAreUndoneOneAfterAnother() throws {
        let trading = try Trading()
        trading.scan(pineco)
        trading.scan(eevee)
        trading.scan(heracross)
        let all = trading.trade.cards
        #expect(trading.trade.lastRemoval == nil)
        trading.trade.remove(all[0].id)
        trading.wait()
        trading.trade.remove(all[1].id)
        #expect(trading.trade.lastRemoval == [all[1]])
        trading.wait()
        #expect(trading.trade.undoRemoval())
        #expect(trading.trade.cards == [all[1], all[2]])
        trading.wait()
        #expect(trading.trade.undoRemoval())
        #expect(trading.trade.cards == all)
        trading.wait()
        #expect(!trading.trade.undoRemoval())
    }

    @Test func clearingIsUndoneAndTheNextScanEndsThat() throws {
        let trading = try Trading()
        trading.own(pineco)
        trading.scan(pineco)
        trading.scan(eevee)
        let all = trading.trade.cards
        trading.trade.clear()
        trading.trade.clear()
        #expect(trading.trade.cards.isEmpty && trading.trade.lastRemoval?.count == 2)
        trading.wait()
        trading.trade.undoRemoval()
        #expect(trading.trade.cards == all)
        trading.trade.clear()
        trading.scan(heracross)
        #expect(trading.trade.lastRemoval == nil)
    }

    @Test func aReturnedCardFindsAnotherCopyWhenItsOwnIsTaken() throws {
        let trading = try Trading()
        let good = trading.own(pineco, "normal", "good")
        trading.scan(pineco)
        trading.scan(eevee)
        trading.away(1)
        trading.scan(pineco)
        let theirs = trading.top.id, ours = trading.trade.cards[2].id
        trading.trade.remove(ours)
        trading.wait()
        trading.trade.move(theirs)
        #expect(trading.top.copy == good)
        trading.wait()
        trading.trade.undoRemoval()
        let returned = try #require(trading.trade.row(ours)?.card)
        #expect(returned.side == .ours && returned.copy == nil && returned.place == 1)
    }

    @Test func nothingUnderAFingerChangesTwice() throws {
        let trading = try Trading()
        trading.scan(pineco)
        trading.scan(eevee)
        trading.away(1)
        trading.trade.scanned(heracross)
        let id = trading.top.id
        #expect(!trading.trade.open(id) && !trading.trade.move(id) && !trading.trade.remove(id))
        #expect(trading.trade.opened == nil && trading.trade.cards.count == 3)
        trading.wait(0.5)
        #expect(trading.trade.open(id) && trading.trade.remove(id))
        #expect(trading.trade.opened == nil)
        #expect(!trading.trade.undoRemoval() && !trading.trade.move(trading.top.id))
        // These don't wait.
        trading.trade.setVersion("reverse", of: trading.top.id)
        trading.trade.setCondition("good", of: trading.top.id)
        #expect(trading.top.condition == "good")
        trading.trade.clear()
        #expect(trading.trade.cards.isEmpty)
        // A clock set back doesn't make it wait for years.
        trading.wait(-100)
        #expect(trading.trade.undoRemoval())
    }
}

struct TradeKeeping {
    @Test func keptInAFileAndReadAgain() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "portfolio.sqlite")
        let database = try PortfolioDatabase(url: url, owner: "mira")
        let trading = try Trading(database: database)
        trading.own(pineco, "reverse", "good")
        trading.scan(pineco)
        trading.scan(eevee)
        trading.scan(heracross)
        trading.trade.setCondition("poor", of: trading.top.id)
        trading.trade.move(trading.trade.cards[2].id)
        trading.wait()
        trading.trade.remove(trading.trade.cards[2].id)
        let cards = trading.trade.cards
        database.close()
        let again = Trade(portfolio: portfolio(try PortfolioDatabase(url: url, owner: "mira")))
        #expect(!again.isOn && again.cards.isEmpty)
        again.load()
        #expect(again.cards == cards && cards.count == 2)
        #expect(again.latest == nil && again.lastRemoval == nil && again.scans == 0)
    }

    @Test func worksWithoutADatabaseAndWhenSavingFails() throws {
        let trade = Trade(portfolio: Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged }, now: stepping())
        trade.turnOn()
        #expect(trade.scanned(pineco) && trade.cards.count == 1)
        #expect(trade.move(trade.cards[0].id) && trade.cards[0].side == .ours)

        let database = try PortfolioDatabase.inMemory()
        let owned = portfolio(database)
        let closed = Trade(portfolio: owned, now: stepping())
        database.close()
        #expect(closed.scanned(pineco) && closed.cards.count == 1)
        #expect(!owned.saveFailed)
    }

    @Test func thePortfolioIsNeverChanged() throws {
        let database = try PortfolioDatabase.inMemory()
        let trading = try Trading(prices: [pineco.id: [euro(1)]], database: database)
        trading.own(pineco, "normal", "good")
        trading.own(eevee)
        let entries = trading.owned.entries, saved = try database.entries(), unsent = try database.unsent()
        var changes = 0
        trading.owned.changed = { changes += 1 }
        trading.scan(pineco)
        trading.scan(eevee)
        trading.scan(heracross, version: "holo")
        trading.trade.move(trading.top.id)
        trading.wait()
        trading.trade.setVersion("reverse", of: trading.top.id)
        trading.trade.setCondition("poor", of: trading.top.id)
        trading.trade.remove(trading.top.id)
        trading.wait()
        trading.trade.undoRemoval()
        trading.wait()
        trading.trade.clear()
        trading.wait()
        trading.trade.undoRemoval()
        trading.trade.turnOff()
        #expect(trading.owned.entries == entries && trading.owned.additions.isEmpty)
        #expect(try database.entries() == saved && database.unsent() == unsent)
        #expect(changes == 0)
    }
}

private func accept(_ card: Card, how: ScanTracker.Match = .number) -> ScanUpdate {
    ScanUpdate(event: .accept(card, how: how), present: true, stamp: "1")
}
private let another = ScanUpdate(present: true, other: true), same = ScanUpdate(present: true), nothing = ScanUpdate()
private let choose = ScanUpdate(event: .choose([pineco, eevee]), present: true, stamp: "2")

/// What the recogniser hears, while the scanner is in trade mode or leaves it.
struct TradeScanModel {
    private final class Heard { var answers: [Card?] = []; var restarts = 0 }

    private let clock = TradeClock()
    private let heard = Heard()
    private let owned = portfolio()
    private let model: ScanModel
    private var trade: Trade { model.trade }

    init() {
        model = ScanModel(portfolio: owned, answered: { [heard] in heard.answers.append($0) }, restart: { [heard] in heard.restarts += 1 },
                          now: { [clock] in clock.time })
    }

    @Test func onAndOff() {
        model.setTrading(false)
        #expect(heard.restarts == 0)
        model.receive(accept(pineco))
        model.setTrading(true)
        #expect(trade.isOn && model.state == .idle && heard.restarts == 1)
        model.setTrading(true)
        #expect(heard.restarts == 1)
        model.receive(accept(pineco, how: .numberOnly))
        #expect(trade.cards.map(\.numberOnly) == [true])
        #expect(model.state == .idle && model.foundCount == 1 && model.recent.count == 1 && model.offer == nil)
        model.receive(same)
        #expect(model.state == .idle)
        model.receive(another)
        #expect(model.state == .looking)
        model.receive(accept(eevee))
        #expect(model.state == .idle && trade.cards.count == 2 && model.recent.count == 1)
        model.setTrading(false)
        #expect(!trade.isOn && heard.restarts == 2)
        model.receive(accept(eevee))
        #expect(model.foundCount == 2 && trade.cards.count == 2)
        #expect(model.recent.map(\.card) == [eevee, pineco])
        #expect(owned.entries.isEmpty)
    }

    @Test func theCardThatIsHeldIsNotAddedTwiceUntilItHasBeenAway() {
        model.setTrading(true)
        model.receive(accept(pineco))
        model.receive(accept(pineco))
        #expect(trade.cards.count == 1)
        model.receive(nothing)
        clock.time += 1
        model.receive(accept(pineco))
        #expect(trade.cards.count == 2)
    }

    @Test func choicesLeftWhenTurningOn() {
        model.receive(choose)
        model.preview(eevee)
        model.setTrading(true)
        #expect(model.state == .idle && model.previewed == nil && heard.answers == [nil])
    }

    @Test func aChoiceGoesIntoTheTrade() {
        model.setTrading(true)
        model.receive(choose)
        model.preview(eevee)
        #expect(model.addPreviewed(version: "normal"))
        #expect(trade.cards.map(\.card.id) == [eevee.id] && !trade.cards[0].versionChosen)
        #expect(heard.answers == [eevee] && model.previewed == nil && model.state == .idle && model.chosenCount == 1)
        #expect(model.recent.isEmpty && owned.entries.isEmpty)
        model.receive(another, times: 1)
        model.receive(accept(pineco))
        model.receive(choose)
        // One of them never was away.
        #expect(heard.answers == [eevee, pineco] && model.state == .idle && trade.cards.count == 2)
    }

    @Test func anotherVersionThanTheFirstIsChosen() {
        let model = ScanModel(portfolio: Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged })
        model.setTrading(true)
        model.receive(choose)
        model.preview(eevee)
        #expect(model.addPreviewed(version: "reverse"))
        #expect(model.trade.cards.map(\.version) == ["reverse"] && model.trade.cards[0].versionChosen)
    }

    @Test func nothingIsAddedBehindACardOrAList() {
        model.setTrading(true)
        model.receive(accept(pineco))
        clock.time += 1
        #expect(trade.open(trade.cards[0].id))
        #expect(model.offer == .card(trade.cards[0].id))
        #expect(!model.receive(accept(eevee)))
        #expect(!model.receive(choose))
        #expect(model.receive(another))
        #expect(model.receive(ScanUpdate(failure: "no graphics")))
        #expect(model.state == .idle && trade.cards.count == 1)
        trade.opened = nil
        trade.list = .ours
        #expect(!model.receive(accept(eevee)))
        trade.list = nil
        #expect(model.offer == nil)
        #expect(model.receive(accept(eevee)))
        #expect(trade.cards.count == 2)
    }

    @Test func unknownSet() {
        model.setTrading(true)
        model.receive(ScanUpdate(present: true, other: true, unknownNumber: "12/86"))
        #expect(model.state == .unknownSet("12/86", coming: false) && trade.cards.isEmpty)
    }
}

private extension ScanModel {
    func receive(_ update: ScanUpdate, times: Int) { for _ in 0..<times { receive(update) } }
}
