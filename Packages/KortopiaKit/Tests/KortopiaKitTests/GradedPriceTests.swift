import Foundation
import GRDB
import Testing
@testable import KortopiaKit

private typealias Slab = PretendServer.Slab

private let nine = Grading(company: "moss", grade: "9"), ten = Grading(company: "moss", grade: "10")

/// What is saved, by company and grade, whatever the currency.
private func amount(_ database: PortfolioDatabase, _ grading: Grading = nine, card: String = "en/sv01-001", version: String = "normal") throws -> Int? {
    try database.gradedPrices()[card, version, grading]?.amount
}

private func rows(_ database: PortfolioDatabase) throws -> Int {
    try database.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM gradedPrice")! }
}

private func rates(_ day: String, dollar: Double) -> ExchangeRates { ExchangeRates(day: Day(day)!, rates: ["USD": dollar]) }

/// The prices for a company and a grade, and the days that count with them.
@Suite(.timeLimit(.minutes(1))) struct GradedPriceSyncTests {
    let server = PretendServer()
    let phone: Phone

    init() throws {
        server.takeGradings()
        server.takeGradedPrices()
        phone = try Phone(server)
        try phone.portfolio.add(card(), version: "normal")
    }

    private var portfolio: PortfolioDatabase { phone.portfolio }
    private func told(_ data: SyncedData = .gradedPrices) -> Int { phone.changed.withLock { $0.filter { $0 == data }.count } }
    private var asked: [String?] { server.change { $0.gradedAsked } }
    private func cursor() async throws -> String? { try await GradedPriceFeed(portfolio: portfolio).cursor() }
    private func sync() async throws { try await phone.engine.sync(.everything) }

    private func three() {
        server.price(Slab(market: 4200), Slab(grade: "10", market: 15000), Slab(version: "reverse", low: 900))
    }

    @Test func theyAreSavedByAllThatTellsThemApartAndOnlyChangesAreTold() async throws {
        server.price(Slab(market: 4200), Slab(grade: "10", market: 15000, low: 1), Slab(version: "reverse", low: 900), Slab(company: "cove", market: 5),
                     Slab(source: "other", market: 6), Slab(currency: "EUR", market: 7), Slab(card: "en/sv01-002", market: 8))
        try await sync()
        // The one of a card that isn't in the portfolio isn't sent.
        #expect(try rows(portfolio) == 6 && told() == 1)
        // The first by the name of the source, and then by currency.
        #expect(try amount(portfolio) == 6 && amount(portfolio, ten) == 15000 && amount(portfolio, version: "reverse") == 900)
        #expect(try amount(portfolio, Grading(company: "cove", grade: "9")) == 5 && amount(portfolio, card: "en/sv01-002") == nil)
        let first = try await cursor()
        try await sync()
        #expect(first != nil && asked == [nil, first] && told() == 1)
        server.price(Slab(market: 4200)) // renewed, to the same
        try await sync()
        #expect(told() == 1)
        server.price(Slab(grade: "10", market: 16000))
        try await sync()
        #expect(try amount(portfolio, ten) == 16000 && told() == 2)
        server.price(Slab(grade: "10", day: "2030-06-18", market: 16000))
        try await sync()
        #expect(try portfolio.gradedPrices()["en/sv01-001", "normal", ten]?.day == Day("2030-06-18") && told() == 3)
    }

    @Test func aPriceThatIsTakenAwayGoes() async throws {
        three()
        try await sync()
        server.price(Slab())
        try await sync()
        #expect(try amount(portfolio) == nil && rows(portfolio) == 2 && told() == 2)
    }

    @Test func aCardThatComesBackBringsAllItsPricesAlsoThoseThatAreGone() async throws {
        three()
        try await sync()
        let copy = try portfolio.entries()[0].copies[0].id
        try portfolio.remove([copy])
        try await phone.engine.sync(.portfolio)
        #expect(try rows(portfolio) == 3) // nothing is said when a card leaves
        server.price(Slab())
        try await sync()
        #expect(try rows(portfolio) == 3)
        try portfolio.add(card(), version: "normal")
        try await phone.engine.sync(.portfolio)
        #expect(try amount(portfolio) == nil && amount(portfolio, ten) == 15000 && rows(portfolio) == 2)
    }

    @Test func startingOverKeepsWhatDoesNotComeAgainUntilAllHaveCome() async throws {
        three()
        try await sync()
        server.change { state in
            state.pageSize = 1
            state.gradedPrices!.removeAll { $0.slab.grade == "10" }
            // The portfolio's answer, then the prices: refused, one page, and nothing more.
            state.trouble = [.slow(.zero), .status(410, "cursor_expired"), .slow(.zero), .noAnswer]
        }
        await #expect(throws: ServerError.noAnswer) { try await sync() }
        #expect(try rows(portfolio) == 3 && told() == 1)
        try await sync()
        #expect(try rows(portfolio) == 2 && amount(portfolio, ten) == nil && told() == 2)
    }

    @Test func aCutOffAnswerSavesNeitherPricesNorCursor() async throws {
        three()
        // A new phone fetches the portfolio first, and sends the card then.
        server.change { $0.trouble = [.slow(.zero), .slow(.zero), .cutOff] }
        await #expect(throws: ServerError.unreadable) { try await sync() }
        #expect(try rows(portfolio) == 0 && told() == 0)
        #expect(try await cursor() == nil)
        try await sync()
        #expect(try rows(portfolio) == 3)
        #expect(try await cursor() != nil)
    }

    @Test func anOlderServerHasNoneAndIsAskedAgainOnlyWithEverything() async throws {
        three()
        try await sync()
        server.change { $0.gradedPrices = nil }
        try await sync() // no failure
        #expect(try rows(portfolio) == 0 && told() == 2 && asked.count == 2)
        #expect(try await cursor() == nil)
        try portfolio.add(card(), version: "reverse")
        try await phone.engine.sync(.portfolio)
        #expect(asked.count == 2 && server.copies("mira").count == 2)
        try await sync()
        #expect(asked.count == 3 && told() == 2)
        server.price(Slab(market: 4200))
        try await sync()
        #expect(try amount(portfolio) == 4200 && asked.last == .some(nil))
    }

    @Test func aServerThatNeverHadThemIsNoFailure() async throws {
        server.change { $0.gradedPrices = nil }
        try await sync()
        try await phone.engine.sync(.portfolio)
        #expect(asked == [nil] && told() == 0 && !server.paths.contains("/portfolio/graded-prices"))
        #expect(server.change { $0.historyAsked }.isEmpty)
    }

    @Test func theyComeAfterAChangeToThePortfolioToo() async throws {
        server.price(Slab(market: 4200), Slab(card: "en/sv01-002", market: 800))
        try await phone.engine.sync(.portfolio)
        #expect(try server.paths == ["/portfolio/sync", "/portfolio/sync", "/portfolio/graded-prices"] && amount(portfolio) == 4200 && told() == 1)
        try portfolio.add(card("sv01-002"), version: "normal")
        try await phone.engine.sync(.portfolio)
        #expect(try amount(portfolio, card: "en/sv01-002") == 800 && told() == 2)
        #expect(!server.paths.contains("/portfolio/values"))
    }

    @Test func aChangeMadeWhileTheyComeBringsTheNewCardsPricesToo() async throws {
        three()
        server.price(Slab(card: "en/sv01-002", market: 800))
        let phone = phone
        server.change {
            $0.pageSize = 2
            $0.trouble = [.slow(.zero), .slow(.zero), .meanwhile {
                try phone.portfolio.add(card("sv01-002"), version: "normal")
                Task { try? await phone.engine.sync(.portfolio) }
                try await Task.sleep(for: .milliseconds(200)) // until the engine has heard of it
            }]
        }
        try await sync()
        let sync = "/portfolio/sync", graded = "/portfolio/graded-prices"
        #expect(Array(server.paths.prefix(5)) == [sync, sync, graded, sync, graded])
        #expect(try amount(portfolio, card: "en/sv01-002") == 800 && rows(portfolio) == 4)
    }

    @Test func theyAreOneUsersOwnAndNotThereForTheNextOne() async throws {
        three()
        try await sync()
        await phone.engine.stop()
        portfolio.close()
        try phone.store.signOut(phone.connection)
        server.change { $0.keys["next"] = "theo" }
        let account = try phone.store.signIn(ServerSession(key: "next", user: ServerUser(id: "theo", username: "theo")), to: server.address)
        #expect(try phone.store.portfolio(of: account).gradedPrices().isEmpty)
    }

    // MARK: The value of each day

    private func part(_ value: Int, fromPrices: Int? = 0) -> PortfolioDay.Graded {
        .init(source: "slabsales", currency: "USD", value: value, fromPrices: fromPrices, fromCards: fromPrices.map { _ in 0 })
    }

    private func sevenDays(_ graded: [PortfolioDay.Graded] = []) {
        server.work("mira", (1...7).map { PretendServer.Value(day: "2030-06-0\($0)", value: $0 * 100, fromPrices: $0 == 1 ? nil : 10, graded: graded) })
    }

    private var values: [Int] { get throws { try portfolio.days().map(\.value) } }

    @Test func theGradedDaysAreOnlyAskedForWithExchangeRates() async throws {
        sevenDays([part(2500)])
        try await sync()
        #expect(server.change { $0.valuesGraded } == [false])
        #expect(try portfolio.days().allSatisfy { $0.graded.isEmpty })
        try phone.catalog.store(rates("2030-06-07", dollar: 1.25))
        try await sync()
        // Another kind of cursor: refused, and all come again.
        #expect(server.change { $0.valuesGraded } == [false, true, true])
        #expect(try portfolio.days().count == 7 && portfolio.days().allSatisfy { $0.graded == [part(2500)] })
        #expect(told(.values) == 2)
        try await sync()
        #expect(told(.values) == 2)
    }

    @Test func onANewPhoneTheRatesMayComeAfterTheDays() async throws {
        sevenDays([part(2500)])
        // The rates are there when the prices are asked for, and not before the days have been.
        server.change {
            $0.ratesTrouble = .noAnswer
            $0.trouble = [.slow(.zero), .slow(.zero), .slow(.zero), .meanwhile { [catalog = phone.catalog] in try catalog.store(rates("2030-06-07", dollar: 1.25)) }]
        }
        await #expect(throws: ServerError.noAnswer) { try await sync() }
        #expect(server.change { $0.valuesGraded } == [false, true, true])
        #expect(try portfolio.days().count == 7 && portfolio.days().allSatisfy { $0.graded == [part(2500)] })
    }

    @Test func theDaysFromBeforeAreShownUntilAllTheGradedOnesHaveCome() async throws {
        sevenDays([part(2500)])
        try await sync()
        let before = try portfolio.days()
        try phone.catalog.store(rates("2030-06-07", dollar: 1.25))
        server.work("mira", [PretendServer.Value(day: "2030-06-07", value: 750, fromPrices: 60, graded: [part(2500)])])
        server.change {
            $0.pageSize = 3
            // The portfolio's answer, the prices, the days: refused, one page, and nothing more.
            $0.trouble = [.slow(.zero), .slow(.zero), .slow(.zero), .slow(.zero), .noAnswer]
        }
        await #expect(throws: ServerError.noAnswer) { try await sync() }
        #expect(try portfolio.days() == before)
        #expect(told(.values) == 1)
        try await sync()
        #expect(try values == [100, 200, 300, 400, 500, 600, 750] && portfolio.days().allSatisfy { !$0.graded.isEmpty })
        #expect(told(.values) == 2)
    }

    @Test func aDayWithAnotherGradedPartIsTold() async throws {
        try phone.catalog.store(rates("2030-06-07", dollar: 1.25))
        sevenDays([part(2500)])
        try await sync()
        server.work("mira", [PretendServer.Value(day: "2030-06-07", value: 700, fromPrices: 10, graded: [part(2600, fromPrices: 100)])])
        try await sync()
        #expect(try portfolio.days().last?.graded == [part(2600, fromPrices: 100)] && told(.values) == 2)
    }

    @Test func anOlderServerGivesTheDaysWithoutGradedOnes() async throws {
        server.change { $0.gradedPrices = nil }
        try phone.catalog.store(rates("2030-06-07", dollar: 1.25))
        sevenDays([part(2500)])
        try await sync()
        try await sync()
        #expect(try values.count == 7 && portfolio.days().allSatisfy { $0.graded.isEmpty })
        #expect(server.change { $0.valuesGraded } == [true, true])
    }

    // MARK: The rates of earlier days

    private var historyAsked: [String?] { server.change { $0.historyAsked } }

    private func history(_ days: [String: Double]) { server.change { $0.history = days.map { ($0.key, ["USD": $0.value]) } } }

    private var dollar: Double? { phone.catalog.rateHistory(of: ["USD"]).perEuro("USD", on: Day("2030-06-20")!) }

    @Test func theRatesOfEarlierDaysAreNotFetchedWithoutAnythingGraded() async throws {
        history(["2030-06-07": 1.25])
        sevenDays()
        try await sync()
        #expect(historyAsked.isEmpty && dollar == nil)
    }

    @Test func theyAreFetchedWithAGradedPriceAndFromTheNewestOneTheNextTime() async throws {
        server.price(Slab(market: 4200))
        history(["2030-06-07": 1.25, "2030-06-06": 1.2])
        try await sync()
        #expect(historyAsked == [nil] && dollar == 1.25 && told(.values) == 1)
        try await sync()
        #expect(historyAsked == [nil, "2030-06-07"] && told(.values) == 1)
        history(["2030-06-07": 1.26, "2030-06-06": 1.2, "2030-06-10": 1.3])
        try await sync()
        let saved = phone.catalog.rateHistory(of: ["USD"])
        #expect(historyAsked.last == "2030-06-07" && told(.values) == 2)
        #expect(saved.perEuro("USD", on: Day("2030-06-07")!) == 1.26 && saved.perEuro("USD", on: Day("2030-06-06")!) == 1.2 && dollar == 1.3)
    }

    @Test func aPhoneThatOnlyHasGradedDaysFetchesThemAfterTheDays() async throws {
        try phone.catalog.store(rates("2030-06-07", dollar: 1.25))
        server.work("mira", [PretendServer.Value(day: "2030-06-07", value: 700, fromPrices: nil, graded: [part(2500, fromPrices: nil)])])
        history(["2030-06-07": 1.25])
        try await sync()
        #expect(try rows(portfolio) == 0 && historyAsked == [nil] && dollar == 1.25)
    }

    @Test func aServerWithoutRatesOfEarlierDaysIsNoFailure() async throws {
        server.price(Slab(market: 4200))
        try await sync()
        #expect(historyAsked == [nil] && dollar == nil && told(.values) == 1)
    }

    @Test func troubleWithThemIsToldAndKeepsNothingBack() async throws {
        server.price(Slab(market: 4200))
        sevenDays()
        server.change { $0.historyTrouble = .status(503, "busy") }
        await #expect(throws: ServerError.self) { try await sync() }
        #expect(try values.count == 7 && amount(portfolio) == 4200)
    }

    // MARK: The sample

    @Test(arguments: [1, 3, 30, 365]) func theSampleHistoryWithGradedPricesAddsUp(count: Int) throws {
        let database = try SampleData.database(history: count, invented: true, graded: true), catalog = try SampleData.catalog()
        let days = try database.days(), graded = try database.gradedPrices(), shares = try database.shares(), entries = try database.entries()
        let prices = catalog.prices(entries.map(\.card.id)), dollar = catalog.rates()!.perEuro("USD")!
        var cents = 0, slabs = 0
        for entry in entries {
            for copy in entry.copies {
                if let own = copy.grading.flatMap({ graded[entry.card.id, entry.version, $0] }) {
                    slabs += own.amount
                } else {
                    cents += prices[entry.card.id]?.price(for: entry.version).flatMap { shares.cents(of: $0, condition: copy.condition, graded: copy.grading != nil) } ?? 0
                }
            }
        }
        #expect(slabs == 50_850 && days.count == count && days.allSatisfy { $0.graded.count == 1 })
        #expect(days.last?.value == cents && days.last?.graded[0].value == slabs)
        let euro = PortfolioDay.inEuro(days, catalog.rateHistory(of: ["USD"]).with(catalog.rates()))
        #expect(euro.count == count && euro.last?.value == Int((Double(cents) + Double(slabs) / dollar).rounded()))
    }

    @Test func theSampleHasNoGradedPricesUnlessAskedFor() throws {
        #expect(try SampleData.database(history: 3, invented: true).gradedPrices().isEmpty)
        #expect(try SampleData.database(history: 3, graded: true).gradedPrices().isEmpty)
    }
}

/// Days in one line in euro.
struct DaysInEuro {
    private func day(_ number: Int) -> Day { Day("2030-06-0\(number)")! }

    private func part(_ value: Int, _ fromPrices: Int? = nil, _ fromCards: Int? = nil) -> PortfolioDay.Graded {
        .init(source: "slabsales", currency: "USD", value: value, fromPrices: fromPrices, fromCards: fromCards)
    }

    private func rates(_ dollar: [Int: Double]) -> RateHistory { RateHistory(dollar.map { (day($0.key), "USD", $0.value) }) }

    @Test func eachDayWithItsOwnRateOrTheLastOneBeforeAndARateThatMovesIsPrices() {
        let days = [
            PortfolioDay(day: day(1), value: 1000, fromPrices: nil, graded: [part(2500)]),
            PortfolioDay(day: day(2), value: 1100, fromPrices: 100, graded: [part(2750, 250, 0)]),
            PortfolioDay(day: day(3), value: 1100, fromPrices: 0, graded: [part(2750, 0, 0)]),
        ]
        #expect(PortfolioDay.inEuro(days, rates([1: 1.25, 3: 1.1])) == [
            PortfolioDay(day: day(1), value: 3000, fromPrices: nil),
            // 100 for the ordinary ones and 2.50 dollars at the rate of the 1st, which the 2nd has too.
            PortfolioDay(day: day(2), value: 3300, fromPrices: 300),
            // Only the rate moved: no cards came or went.
            PortfolioDay(day: day(3), value: 3600, fromPrices: 300),
        ])
    }

    @Test func aDayBeforeAllRatesIsLeftOut() {
        let days = [1, 2].map { PortfolioDay(day: day($0), value: 100, fromPrices: 5, graded: [part(250, 0, 0)]) }
        #expect(PortfolioDay.inEuro(days, rates([2: 1.25])) == [PortfolioDay(day: day(2), value: 300, fromPrices: 5)])
        #expect(PortfolioDay.inEuro(days, RateHistory()) == [])
    }

    @Test func theDayACopyGetsItsFirstGradedPriceCountsAsCards() {
        let days = [
            PortfolioDay(day: day(1), value: 1000, fromPrices: nil),
            PortfolioDay(day: day(2), value: 400, fromPrices: 0, graded: [part(1250, 0, 1250)]),
        ]
        let euro = PortfolioDay.inEuro(days, rates([1: 1.25]))
        #expect(euro == [PortfolioDay(day: day(1), value: 1000, fromPrices: nil), PortfolioDay(day: day(2), value: 1400, fromPrices: 0)])
    }

    @Test func daysAllInEuroNeedNoRates() {
        let days = [PortfolioDay(day: day(1), value: 100, fromPrices: nil), PortfolioDay(day: day(2), value: 110, fromPrices: 10)]
        #expect(PortfolioDay.inEuro(days, RateHistory()) == days)
    }

    @Test func whatTheRatesHaveMovedSinceADay() {
        let last = PortfolioDay(day: day(1), value: 1000, fromPrices: 0, graded: [part(2500, 0, 0)])
        #expect(last.movedByRates(rates([1: 1.25, 3: 1]), until: day(3)) == 500)
        #expect(last.movedByRates(rates([1: 1.25, 3: 1]), until: day(2)) == 0)
        #expect(last.movedByRates(RateHistory(), until: day(3)) == 0)
        #expect(PortfolioDay(day: day(1), value: 1000, fromPrices: 0).movedByRates(rates([1: 1.25, 3: 1]), until: day(3)) == 0)
    }

    @Test func aRateIsThatOfTheDayOrTheLastOneBefore() {
        let history = RateHistory([(day(5), "USD", 1.3), (day(2), "USD", 1.2), (day(3), "SEK", 11)])
        #expect([1, 2, 4, 5, 9].map { history.perEuro("USD", on: day($0)) } == [nil, 1.2, 1.2, 1.3, 1.3])
        #expect(history.perEuro("EUR", on: day(1)) == 1 && history.perEuro("NOK", on: day(9)) == nil && history.perEuro("SEK", on: day(9)) == 11)
    }

    @Test func theNewestRatesAreAddedUnlessTheHistoryIsNewer() {
        let history = rates([2: 1.2, 4: 1.3])
        func newest(_ number: Int, _ dollar: Double) -> ExchangeRates { ExchangeRates(day: day(number), rates: ["USD": dollar]) }
        func dollar(_ history: RateHistory) -> [Double?] { [2, 4, 6].map { history.perEuro("USD", on: day($0)) } }
        #expect(dollar(history.with(newest(6, 1.4))) == [1.2, 1.3, 1.4])
        #expect(dollar(history.with(newest(4, 1.4))) == [1.2, 1.4, 1.4])
        #expect(dollar(history.with(newest(3, 1.4))) == [1.2, 1.3, 1.3])
        #expect(history.with(nil) == history)
        #expect(RateHistory().with(newest(2, 1.2)).perEuro("USD", on: day(2)) == 1.2)
    }
}
