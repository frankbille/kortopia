import CardScanner
import Foundation
import Testing
@testable import KortopiaKit
@testable import AppLogic

private func moment(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private func day(_ text: String, _ value: Int, _ fromPrices: Int? = nil) -> PortfolioDay {
    PortfolioDay(day: Day(text)!, value: value, fromPrices: fromPrices)
}

private final class Clock {
    var now: Date
    init(_ text: String) { now = moment(text) }
}

private let served = [day("2020-06-13", 800), day("2020-06-14", 1000, 200)]

/// As a sync would.
private func write(_ shares: ConditionShares, in database: PortfolioDatabase) throws {
    try database.db.write { _ = try PortfolioDatabase.save($0, shares) }
}

private func price(_ eur: Double, on day: String) -> CardPrices { CardPrices(cardID: "en/sv01-001", day: day, prices: [euro(eur)]) }

/// The server's two days, and one copy of a card at €10 that was there before them. The phone's prices are from the last day.
/// In the past, so that a card added by a test is newer than all of it.
private struct Rig {
    let database: PortfolioDatabase
    let catalog = Catalog.inMemory()
    let portfolio: Portfolio
    let clock = Clock("2020-06-15T12:00:00Z")
    let history: ValueHistory

    init(_ days: [PortfolioDay] = served, allPrices: Bool = true, database: PortfolioDatabase? = nil) throws {
        let database = try database ?? .inMemory(), clock = clock
        try database.add(SavedCard(card()), version: "normal", at: moment("2020-06-01T12:00:00Z"))
        if !days.isEmpty { try database.store(days) }
        try catalog.store(price(10, on: "2020-06-14"))
        if allPrices { try catalog.markComplete() }
        self.database = database
        portfolio = AppLogicTests.portfolio(database, catalog: catalog)
        // As the screen does when it opens.
        portfolio.prices.load(portfolio.entries.map(\.card.id))
        history = ValueHistory(database: database) { clock.now }
    }

    var graph: ValueGraph { history.graph(of: portfolio, portfolio.totals, period: .all) }
    var values: [Int] { graph.points.map(\.value) }
    /// What prices and cards did from the first point to the last.
    var amounts: [Int] {
        let change = graph.change(to: graph.points.last!)
        return [change.prices, change.cards]
    }
}

struct ValueHistoryReading {
    @Test func emptyUntilLoadedAndReadOnce() async throws {
        let rig = try Rig()
        #expect(rig.history.days == [] && rig.values == [1000])
        rig.history.load()
        #expect(rig.history.days == served && rig.values == [800, 1000, 1000])
        #expect(rig.amounts == [200, 0])
        let more = [day("2020-06-12", 700)] + served
        try rig.database.store(more)
        rig.history.load()
        #expect(rig.history.days == served)
        await rig.history.reload()
        #expect(rig.history.days == more && rig.values == [700, 800, 1000, 1000])
    }

    @Test func aSyncShowsNewDays() async throws {
        let rig = try Rig([])
        rig.history.load()
        #expect(rig.values == [1000] && rig.graph.periods == [])
        try rig.database.store(served)
        await rig.history.reload()
        #expect(rig.values == [800, 1000, 1000])
    }

    @Test func nothingWithoutADatabase() async {
        let owned = Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged }
        let history = ValueHistory(database: nil)
        history.load()
        await history.reload()
        let graph = history.graph(of: owned, owned.totals, period: .month)
        #expect(history.days == [] && graph.points.map(\.value) == [0])
    }

    @Test func onePointUntilAllPricesHaveCome() async throws {
        let rig = try Rig(allPrices: false)
        rig.history.load()
        #expect(rig.history.days == served && !rig.portfolio.prices.complete && rig.values == [1000])
        try rig.catalog.markComplete()
        await rig.portfolio.prices.reload()
        #expect(rig.values == [800, 1000, 1000])
    }
}

struct ValueHistoryChanges {
    @Test func addingAndRemovingAreCardsAtOnce() throws {
        let rig = try Rig()
        rig.history.load()
        rig.portfolio.add(card(), version: "normal")
        #expect(rig.values == [800, 1000, 2000] && rig.amounts == [200, 1000])
        rig.portfolio.setQuantity(1, of: rig.portfolio.entries[0])
        #expect(rig.values == [800, 1000, 1000] && rig.amounts == [200, 0])
        rig.portfolio.remove(rig.portfolio.entries[0])
        #expect(rig.values == [800, 1000, 0] && rig.amounts == [200, -1000])
    }

    @Test func aChangedConditionIsCards() async throws {
        let rig = try Rig()
        try write(SampleData.shares, in: rig.database)
        await rig.portfolio.reload()
        rig.history.load()
        let entry = rig.portfolio.entries[0]
        rig.portfolio.setCondition("poor", of: entry.copies, in: entry)
        #expect(rig.values == [800, 1000, 300] && rig.amounts == [200, -700])
    }

    @Test func aNewPriceBeforeItsDayHasComeIsPricesAndACopyAddedThenIsCards() async throws {
        let rig = try Rig()
        rig.history.load()
        try rig.catalog.store(price(12, on: "2020-06-15"))
        await rig.portfolio.prices.reload()
        #expect(rig.portfolio.prices.day == Day("2020-06-15"))
        #expect(rig.values == [800, 1000, 1200] && rig.amounts == [400, 0])
        rig.portfolio.add(card(), version: "normal")
        #expect(rig.values == [800, 1000, 2400] && rig.amounts == [400, 1200])
        // The server's day says the same.
        try rig.database.store(served + [day("2020-06-15", 2400, 200)])
        await rig.history.reload()
        #expect(rig.values == [800, 1000, 2400] && rig.amounts == [400, 1200])
    }

    @Test func behindOnlyWhenThePricesAreNewerThanTheDays() throws {
        let history = try Rig().history
        #expect(!history.isBehind(Day("2020-06-15"))) // no days: there may be none
        history.load()
        #expect(history.isBehind(Day("2020-06-15")))
        #expect(!history.isBehind(Day("2020-06-14")) && !history.isBehind(nil))
    }

    @Test func searchingChangesNothing() throws {
        let rig = try Rig()
        rig.history.load()
        let before = rig.graph
        #expect(rig.portfolio.list(.init(.value), matching: "no such card").isEmpty)
        #expect(rig.graph == before)
    }

    @Test func offlineAllIsStillThereFromTheFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AppLogicTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "portfolio.sqlite")
        let catalog: Catalog
        let before: ValueGraph
        do {
            let database = try PortfolioDatabase(url: file, owner: "nobody")
            let rig = try Rig(database: database)
            rig.history.load()
            rig.portfolio.add(card(), version: "normal")
            (catalog, before) = (rig.catalog, rig.graph)
            database.close()
        }
        let owned = portfolio(try PortfolioDatabase(url: file, owner: "nobody"), catalog: catalog)
        owned.prices.load(owned.entries.map(\.card.id))
        let history = ValueHistory(database: owned.database) { moment("2020-06-15T12:00:00Z") }
        history.load()
        #expect(history.days == served)
        #expect(history.graph(of: owned, owned.totals, period: .all) == before)
        #expect(before.points.map(\.value) == [800, 1000, 2000])
    }
}

struct ValueHistoryToday {
    /// Summer and winter time.
    @Test(arguments: [
        ("2030-06-15T21:59:59Z", "2030-06-15", "2030-06-15T22:00:00Z", "2030-06-16"),
        ("2030-12-15T22:59:59Z", "2030-12-15", "2030-12-15T23:00:00Z", "2030-12-16"),
    ])
    func todayIsTheDayInCentralEurope(before: String, day: String, after: String, next: String) {
        let clock = Clock(before)
        let history = ValueHistory(database: nil) { clock.now }
        #expect(history.today == Day(day))
        clock.now = moment(after)
        #expect(history.today == Day(day))
        history.look()
        #expect(history.today == Day(next))
    }

    @Test func afterMidnightTheDayBeforeIsItsOwnPointAndTodayHasNoChange() throws {
        let rig = try Rig([day("2030-06-14", 900), day("2030-06-15", 1000, 50)])
        try rig.catalog.store(price(10, on: "2030-06-15"))
        // The rig has read the prices already, and read alone they keep their day.
        let owned = portfolio(rig.database, catalog: rig.catalog), clock = Clock("2030-06-15T21:59:59Z")
        owned.prices.load(owned.entries.map(\.card.id))
        let history = ValueHistory(database: rig.database) { clock.now }
        history.load()
        var graph: ValueGraph { history.graph(of: owned, owned.totals, period: .all) }
        #expect(graph.points.map(\.day) == ["2030-06-14", "2030-06-15"].map { Day($0)! })
        #expect(graph.points.map(\.value) == [900, 1000])
        clock.now = moment("2030-06-15T22:00:00Z")
        history.look()
        #expect(graph.points.map(\.day) == ["2030-06-14", "2030-06-15", "2030-06-16"].map { Day($0)! })
        #expect(graph.points.map(\.value) == [900, 1000, 1000])
        #expect(graph.change(to: graph.points[1]) == graph.change(to: graph.points[2]))
        #expect(graph.change(to: graph.points[2]) == .init(prices: 50, cards: 50, share: 50.0 / 950))
    }
}
