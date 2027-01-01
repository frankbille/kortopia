import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let pineco = card()
private let saved = SavedCard(pineco)

/// Copies of Pineco, the first one newest, that cost €10 as they are, and these prices for grades. A dollar is 0.80 euro.
private func owning(_ copies: [(String, Grading?)] = [("", psa())], graded: [GradedPrice] = [slab()], usual: [VersionPrice] = [euro(10)],
                    rates: ExchangeRates? = dollar(1.25)) throws -> Portfolio {
    let database = try gradingDatabase()
    try database.db.write { _ = try PortfolioDatabase.save($0, ConditionShares(["good": 75, "poor": 30])) }
    for (condition, grading) in copies.reversed() { try addCopy(database, pineco, "normal", condition, grading) }
    try database.store(graded)
    let owned = portfolio(database, catalog: try catalog(prices: [pineco.id: usual]))
    owned.rates = { rates }
    owned.prices.load([pineco.id])
    return owned
}

private func price(_ owned: Portfolio, _ grading: Grading?, condition: String = "", version: String = "normal") -> CopyPrice? {
    owned.price(of: pineco.id, version: version, condition: condition, grading: grading)
}

private func ungraded(_ cents: Double) -> CopyPrice { CopyPrice(price: cents, cents: cents, basis: .asUngraded) }

private func own(_ cents: Double, source: String = "slabsales") -> CopyPrice {
    CopyPrice(price: cents, cents: cents, basis: .grade(source: source, day: Day("2030-06-15")!))
}

struct GradedWorth {
    @Test func onlyThePriceOfItsCompanyGradeAndVersionCounts() throws {
        let owned = try owning(usual: [euro(10), euro(20, "reverse")])
        #expect(price(owned, psa()) == own(2000))
        #expect(price(owned, psa("9", "00001")) == own(2000))
        #expect(price(owned, psa("10")) == ungraded(1000))
        #expect(price(owned, Grading(company: "cgc", grade: "9")) == ungraded(1000))
        #expect(price(owned, psa(), version: "reverse") == ungraded(2000))
        #expect(price(owned, nil) == CopyPrice(price: 1000, cents: 1000, basis: .usual))
        #expect(price(owned, psa("10"))?.worth == Portfolio.Worth(cents: 1000, calculated: false, asUngraded: true))
        #expect(price(owned, psa())?.worth == Portfolio.Worth(cents: 2000, calculated: false, sources: ["slabsales"]))
    }

    @Test func aCardWithoutAnOrdinaryPriceIsWorthTheOneForItsGrade() throws {
        let owned = try owning([("", psa()), ("", psa("10")), ("", nil)], usual: [euro(nil)])
        #expect(price(owned, psa()) == own(2000))
        #expect(price(owned, psa("10")) == nil && price(owned, nil) == nil)
        let entry = owned.entries[0]
        #expect(owned.worth(of: entry) == Portfolio.Worth(cents: 2000, calculated: false, sources: ["slabsales"]))
        #expect(owned.totals == Portfolio.Totals(value: 20, cards: 3, unpriced: 2, sources: ["slabsales"]))
        #expect(owned.total(of: owned.lines(of: pineco.id)) == Portfolio.CopiesTotal(worth: owned.worth(of: entry), unpriced: 2))
    }

    @Test func anEntryWithCopiesOfAllKindsAddsUp() throws {
        let owned = try owning([("", psa()), ("", psa()), ("", psa("10")), ("good", nil), ("", nil)])
        let worth = Portfolio.Worth(cents: 2000 + 2000 + 1000 + 750 + 1000, calculated: true, asUngraded: true, sources: ["slabsales"])
        #expect(owned.worth(of: owned.entries[0]) == worth)
        #expect(owned.total(of: owned.lines(of: pineco.id)) == Portfolio.CopiesTotal(worth: worth, unpriced: 0))
        #expect(owned.totals == Portfolio.Totals(value: 67.5, cards: 5, unpriced: 0, sources: ["slabsales"]))
        #expect(owned.worth(addedAfter: Day(Date(timeIntervalSince1970: 0))) == 6750)
    }

    @Test func theConditionOfAGradedCopyNeverCounts() throws {
        let owned = try owning([("poor", psa()), ("poor", psa("10"))])
        #expect(price(owned, psa(), condition: "poor") == own(2000))
        #expect(price(owned, psa("10"), condition: "poor") == ungraded(1000))
        #expect(owned.totals.value == 30)
    }

    @Test func aPriceThatIsTakenAwayAndAnotherGradeAreFollowedAtOnce() async throws {
        let owned = try owning(graded: [slab(), slab(psa("10"), 10_000)])
        #expect(owned.totals.value == 20)
        let line = owned.lines(of: pineco.id)[0]
        #expect(owned.change(line, .one, .grading(psa("10"))) == .done)
        #expect(owned.totals.value == 80)
        #expect(owned.change(owned.lines(of: pineco.id)[0], .one, .grading(psa("8"))) == .done)
        #expect(owned.totals.value == 10 && owned.totals.sources == [])
        #expect(owned.change(owned.lines(of: pineco.id)[0], .one, .grading(psa())) == .done)
        #expect(owned.totals.value == 20)
        try owned.database!.store([GradedPrice]())
        await owned.reload()
        #expect(owned.gradedPrices.isEmpty && owned.totals.value == 10 && owned.totals.sources == [])
    }

    @Test func dollarsAreConvertedWithTheNewestRateAndShownAsTheyCame() throws {
        let owned = try owning(graded: [slab(psa(), 4200)], rates: dollar(1.17))
        let worth = try #require(owned.worth(of: owned.entries[0]))
        #expect(worth.cents == 4200 / 1.17)
        let dollars = PriceText(currency: ShownCurrency(code: "USD", perEuro: 1.17), locale: Locale(identifier: "en_US"))
        #expect(dollars.worth(worth) == "$42.00")
        #expect(dollars.euro(owned.totals.value) == "$42.00")
    }

    @Test func withoutARateForItsCurrencyTheOrdinaryPriceCounts() throws {
        for rates in [nil, ExchangeRates(day: Day("2030-06-15")!, rates: ["DKK": 7.5])] {
            let owned = try owning(rates: rates)
            #expect(price(owned, psa()) == ungraded(1000))
            #expect(owned.totals.sources == [])
        }
        #expect(try price(owning(graded: [slab(psa(), 4200, currency: "EUR")], rates: nil), psa()) == own(4200))
    }

    @Test func ofTwoSourcesTheFirstByNameCounts() throws {
        let both = [slab(psa(), 2500, source: "slabsales"), slab(psa(), 5000, source: "pokeinvest")]
        for graded in [both, both.reversed()] {
            let owned = try owning(graded: graded)
            #expect(price(owned, psa()) == own(4000, source: "pokeinvest"))
        }
    }
}

struct PriceCredits {
    @Test func onlyPokeInvestIsNamed() {
        let credits = PriceCredit.of(["pokeinvest"])
        #expect(credits.map(\.text) == ["Prices by PokeInvest"])
        #expect(credits.map(\.page) == [URL(string: "https://www.pokeinvest.io")!])
        #expect(PriceCredit.of(["slabsales", "pokeinvest", "cardmarket"]) == credits)
        for sources in [["slabsales"], ["cardmarket"], []] as [Set<String>] { #expect(PriceCredit.of(sources) == []) }
    }

    @Test func theSourceIsOnlyThereWhenItsPriceCounts() throws {
        let graded = [slab(source: "pokeinvest")]
        let counts = try owning([("", psa()), ("", nil)], graded: graded)
        #expect(counts.totals.sources == ["pokeinvest"])
        #expect(counts.total(of: counts.lines(of: pineco.id)).worth?.sources == ["pokeinvest"])
        for owned in [try owning([("", psa("10")), ("", nil)], graded: graded), try owning(graded: graded, rates: nil)] {
            #expect(owned.totals.sources == [])
            #expect(owned.total(of: owned.lines(of: pineco.id)).worth?.sources == [])
        }
    }
}

struct GradedTexts {
    @Test func whatTheLinesSay() throws {
        let english = inEuro("en_US")
        func texts(_ copies: [(String, Grading?)]) throws -> [String?] {
            let owned = try owning(copies)
            return owned.lines(of: pineco.id).compactMap(owned.part).map(english.explanation)
        }
        // The date is kept on one line.
        let day = PriceText.day(Day("2030-06-15")!.date).replacing(" ", with: "\u{a0}")
        #expect(try texts([("", psa())]) == ["Price for this grade from \(day)"])
        #expect(try texts([("", psa()), ("", psa())]) == ["€20.00 each · price for this grade from \(day)"])
        #expect(try texts([("", psa("10"))]) == ["Price of a card that isn't graded"])
        #expect(try texts([("", psa("10")), ("", psa("10"))]) == ["€10.00 each · price of a card that isn't graded"])
    }
}

struct GradedTrade {
    @Test func ourSlabHasThePriceForItsGradeAndTheirCardTheOrdinaryOne() throws {
        let database = try gradingDatabase()
        let id = try addCopy(database, pineco, "normal", "", psa())
        try database.store([slab(source: "pokeinvest")])
        let trading = try Trading(prices: [pineco.id: [euro(10)]], database: database)
        trading.owned.rates = { dollar(1.25) }
        trading.owned.prices.load([pineco.id])
        trading.scan(pineco)
        trading.away(1)
        trading.scan(pineco)
        var comparison: Trade.Comparison { trading.trade.comparison }
        #expect(comparison.ours.cents == 2000 && comparison.ours.sources == ["pokeinvest"])
        #expect(comparison.theirs.cents == 1000 && comparison.theirs.sources == [])
        #expect(comparison.theirs.rows[0].worth == Portfolio.Worth(cents: 1000, calculated: false))
        let mine = comparison.ours.rows[0].card.id
        trading.wait()
        trading.trade.move(mine)
        #expect(comparison.ours.cents == 0 && comparison.ours.sources == [])
        #expect(comparison.theirs.cents == 2000 && comparison.theirs.sources == [])
        trading.wait()
        trading.trade.move(mine)
        let row = try #require(trading.trade.row(mine))
        #expect(row.card.copy == id && row.card.grading == psa() && comparison.ours.cents == 2000 && comparison.theirs.cents == 1000)
    }
}

private func moment(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private func graded(_ value: Int, _ fromPrices: Int? = nil) -> [PortfolioDay.Graded] {
    [.init(source: "slabsales", currency: "USD", value: value, fromPrices: fromPrices, fromCards: fromPrices.map { _ in 0 })]
}

private func day(_ number: Int, _ value: Int, _ fromPrices: Int? = nil, _ parts: [PortfolioDay.Graded] = []) -> PortfolioDay {
    PortfolioDay(day: Day("2020-06-\(number)")!, value: value, fromPrices: fromPrices, graded: parts)
}

/// A card at €10 and a slab of it at 25 dollars, both there before the days.
private let served = [day(13, 800, nil, graded(2500)), day(14, 1000, 200, graded(2500, 0))]

private struct Rig {
    let portfolio: Portfolio
    let history: ValueHistory

    /// - Parameter newest: the newest rate of the dollar, and its day. It was 1.25 on the days before.
    init(_ days: [PortfolioDay] = served, today: Int = 15, newest: ExchangeRates = dollar(1.25, on: "2020-06-14")) throws {
        let database = try gradingDatabase(), added = moment("2020-06-01T12:00:00Z")
        try database.add(saved, version: "normal", at: added)
        try database.add(saved, version: "normal", grading: psa(), at: added)
        try database.store([slab()])
        try database.store(days)
        let catalog = Catalog.inMemory()
        try catalog.store(CardPrices(cardID: pineco.id, day: "2020-06-14", prices: [euro(10)]))
        try catalog.markComplete()
        try catalog.store([dollar(1.25, on: "2020-06-12")])
        try catalog.store(newest)
        portfolio = AppLogicTests.portfolio(database, catalog: catalog)
        portfolio.rates = { catalog.rates() }
        portfolio.prices.load([pineco.id])
        history = ValueHistory(database: database, catalog: catalog) { moment("2020-06-\(today)T12:00:00Z") }
        history.load()
    }

    var graph: ValueGraph { history.graph(of: portfolio, portfolio.totals, period: .all) }
    var values: [Int] { graph.points.map(\.value) }
    var total: Int { Int((portfolio.totals.value * 100).rounded()) }
    /// What prices and cards did from the first point to the last.
    var amounts: [Int] {
        let change = graph.change(to: graph.points.last!)
        return [change.prices, change.cards]
    }
}

struct GradedValueOverTime {
    @Test func theDaysAreOneLineInEuro() async throws {
        let rig = try Rig()
        #expect(rig.values == [2800, 3000, 3000] && rig.total == 3000 && rig.amounts == [200, 0])
        await rig.history.reload()
        #expect(rig.values == [2800, 3000, 3000])
    }

    @Test func theLastDayIsToday() throws {
        let rig = try Rig(today: 14)
        #expect(rig.values == [2800, 3000] && rig.values.last == rig.total && rig.amounts == [200, 0])
    }

    @Test func newerRatesThanTheLastDayArePrices() throws {
        let rig = try Rig(newest: dollar(1, on: "2020-06-15"))
        #expect(rig.total == 3500)
        #expect(rig.values == [2800, 3000, 3500] && rig.amounts == [700, 0])
    }

    @Test func newerRatesOnTheLastDayItselfArePrices() throws {
        let rig = try Rig(today: 14, newest: dollar(1, on: "2020-06-14"))
        #expect(rig.values == [2800, 3500] && rig.values.last == rig.total && rig.amounts == [700, 0])
    }

    @Test func aGradingDoneTodayIsCards() throws {
        let rig = try Rig()
        let line = try #require(rig.portfolio.lines(of: pineco.id).first { $0.grading == nil })
        #expect(rig.portfolio.change(line, .one, .grading(psa())) == .done)
        #expect(rig.total == 4000)
        #expect(rig.values == [2800, 3000, 4000] && rig.amounts == [200, 1000])
    }

    /// A third of a cent in the total is seen in a currency with more of them to a euro.
    @Test func theLastPointIsTheTotalToTheLastDecimal() throws {
        let rig = try Rig(newest: dollar(1.17, on: "2020-06-15")), graph = rig.graph
        #expect(rig.portfolio.totals.value * 100 != Double(graph.points.last!.value))
        #expect(graph.euro(at: graph.points.last!) == rig.portfolio.totals.value && graph.euro(at: graph.points[0]) == 28)
    }

    @Test func whoThePricesInTheGraphAreFromIsKnownAlsoWhenTheyAreGone() throws {
        func sources(_ days: [PortfolioDay], price: GradedPrice?) throws -> Set<String> {
            let rig = try Rig(days)
            try rig.portfolio.database?.db.write { try $0.execute(sql: "DELETE FROM gradedPrice") }
            if let price { try rig.portfolio.database?.store([price]) }
            let now = portfolio(try #require(rig.portfolio.database), catalog: rig.portfolio.catalog)
            now.rates = rig.portfolio.rates
            now.prices.load([pineco.id])
            return rig.history.graph(of: now, now.totals, period: .all).sources
        }
        #expect(try sources([day(13, 1800), day(14, 2000, 200)], price: nil).isEmpty)
        #expect(try sources([day(13, 1800), day(14, 2000, 200)], price: slab()) == ["slabsales"])
        #expect(try sources(served, price: nil) == ["slabsales"])
        // What only went that day was worth nothing any more.
        #expect(try sources([day(13, 1800), day(14, 2000, 200, graded(0, 0))], price: nil).isEmpty)
    }

    /// The server counted the slab as an ungraded card then, and the phone has its price already.
    @Test func untilTheDaysHaveComeAgainTheJumpIsCards() throws {
        let rig = try Rig([day(13, 1800), day(14, 2000, 200)])
        #expect(rig.values == [1800, 2000, 3000] && rig.values.last == rig.total && rig.amounts == [200, 1000])
    }
}
