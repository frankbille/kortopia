import Foundation
import GRDB
import Testing
@testable import KortopiaKit

/// What the portfolio was worth each day, as the server works it out.
@Suite struct ValueFeedTests {
    let server = PretendServer()
    let phone: Phone

    init() throws { phone = try Phone(server) }

    private var portfolio: PortfolioDatabase { phone.portfolio }
    private var told: Int { phone.changed.withLock { $0.filter { $0 == .values }.count } }
    private var asked: Int { server.paths.filter { $0 == "/portfolio/values" }.count }
    private var values: [Int] { get throws { try portfolio.days().map(\.value) } }
    private func saved() throws -> Int { try portfolio.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM portfolioDay")! } }

    private func day(_ number: Int, _ value: Int, fromPrices: Int? = 10, source: String = "cardmarket", currency: String = "EUR") -> PretendServer.Value {
        PretendServer.Value(day: String(format: "2030-06-%02d", number), value: value, fromPrices: fromPrices, source: source, currency: currency)
    }

    private func sevenDays() { server.work("mira", (1...7).map { day($0, $0 * 100, fromPrices: $0 == 1 ? nil : 10) }) }

    private func sync() async throws { try await phone.engine.sync(.everything) }

    @Test func theFirstSyncComesInPages() async throws {
        sevenDays()
        server.change { $0.pageSize = 3 }
        try await sync()
        #expect(asked == 3 && told == 1)
        let days = try portfolio.days()
        #expect(days.map(\.value) == [100, 200, 300, 400, 500, 600, 700])
        #expect(days.first == PortfolioDay(day: Day("2030-06-01")!, value: 100, fromPrices: nil))
        #expect(days.last == PortfolioDay(day: Day("2030-06-07")!, value: 700, fromPrices: 10))
        #expect(try await portfolio.currentDays() == days)
        #expect(server.paths == ["/portfolio/sync"] + Array(repeating: "/portfolio/values", count: 3) + ["/changes/prices", "/changes/cards", "/changes/prices", "/changes/cards"])
    }

    @Test func onlyNewAndChangedDaysComeAfterwards() async throws {
        sevenDays()
        try await sync()
        server.work("mira", [day(7, 750), day(8, 800)])
        let cursor = try await ValueFeed(portfolio: portfolio).cursor()
        try await sync()
        #expect(try values == [100, 200, 300, 400, 500, 600, 750, 800])
        #expect(cursor != nil && told == 2 && asked == 2)
    }

    @Test func theSameAgainTellsNobody() async throws {
        sevenDays()
        try await sync()
        sevenDays() // worked out anew, to the same
        try await sync()
        try await sync()
        #expect(asked == 3 && told == 1)
    }

    @Test func aPageThatSaysTheSameChangesNothing() async throws {
        let feed = ValueFeed(portfolio: portfolio)
        func page(_ fromPrices: String) throws -> ValueFeed.Page {
            try JSONDecoder().decode(ValueFeed.Page.self, from: Data("""
                {"cursor": "a", "more": false, "new": 1, "days": [{"day": "2030-06-15", "source": "cardmarket", "currency": "EUR", "value": 1810\(fromPrices), "copies": 4},
                 {"day": "June", "source": "cardmarket", "currency": "EUR", "value": 1}]}
                """.utf8))
        }
        #expect(try await feed.save(page("")))
        #expect(try await !feed.save(page("")))
        #expect(try await feed.save(page(#", "fromPrices": 60"#)))
        #expect(try await !feed.save(page(#", "fromPrices": 60"#)))
        #expect(try await feed.save(page("")))
        #expect(try portfolio.days() == [PortfolioDay(day: Day("2030-06-15")!, value: 1810, fromPrices: nil)])
    }

    @Test func noDaysAtAllIsToldOnce() async throws {
        try await sync()
        try await sync()
        #expect(try told == 1 && portfolio.days().isEmpty)
    }

    @Test func otherSourcesAndCurrenciesAreKeptButNotRead() async throws {
        server.work("mira", [day(1, 100), day(1, 200, source: "other"), day(1, 300, currency: "USD"), day(2, 400, source: "tcgplayer", currency: "USD")])
        try await sync()
        #expect(try values == [100] && saved() == 4)
    }

    @Test func startingOverKeepsTheOldDaysUntilAllHaveCome() async throws {
        sevenDays()
        try await sync()
        // The server is put back: 6 and 7 June aren't there, and nothing says so.
        server.change { $0.epoch += 1; $0.pageSize = 2; $0.days["mira"]!.removeLast(2) }
        server.work("mira", [day(1, 150)])
        // The portfolio's 410 and its answer. Then the days': 410, one page, and nothing more.
        server.change { $0.trouble = Array(repeating: .slow(.zero), count: 4) + [.noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await sync() }
        #expect(try values.count == 7)
        let before = asked
        try await sync()
        #expect(asked - before == 2) // it went on from where it was
        #expect(try values == [150, 200, 300, 400, 500] && saved() == 5)
        #expect(told > 1)
    }

    @Test func daysThatAreGoneAfterStartingOverAreTold() async throws {
        sevenDays()
        try await sync()
        server.change { $0.epoch += 1; $0.days["mira"]!.removeLast() }
        try await sync()
        #expect(try values.count == 6 && told == 2)
        server.change { $0.epoch += 1 }
        try await sync()
        #expect(told == 2) // all came again, the same
    }

    @Test func aFirstSyncThatIsCutOffShowsNothingUntilAllHaveCome() async throws {
        sevenDays()
        server.change { $0.pageSize = 3; $0.trouble = [.slow(.zero), .slow(.zero), .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await sync() }
        #expect(try portfolio.days().isEmpty && saved() == 3)
        let before = asked
        try await sync()
        #expect(asked - before == 2) // not the first page again
        #expect(try values.count == 7)
    }

    @Test(arguments: [PretendServer.Trouble.status(503, "busy"), .status(404, nil), .answer(200, "{}")])
    func troubleWithTheDaysKeepsNothingElseBack(trouble: PretendServer.Trouble) async throws {
        try await phone.engine.sync(.portfolio)
        server.deliver(cards: ["en/sv01-001": "Pineco"], prices: ["en/sv01-001": 100])
        try portfolio.add(card(), version: "normal")
        server.change { $0.trouble = [.slow(.zero), trouble] }
        await #expect(throws: ServerError.self) { try await sync() }
        #expect(server.copies("mira").count == 1)
        #expect(phone.catalog.card("en/sv01-001") != nil && phone.catalog.prices(["en/sv01-001"]).count == 1)
    }

    @Test func aChangeMadeWhileTheDaysComeIsSentBetweenThePages() async throws {
        sevenDays()
        let phone = phone
        server.change {
            $0.pageSize = 3
            $0.trouble = [.slow(.zero), .meanwhile {
                try phone.portfolio.add(card(), version: "normal")
                Task { try? await phone.engine.sync(.portfolio) }
                try await Task.sleep(for: .milliseconds(200)) // until the engine has heard of it
            }]
        }
        try await sync()
        #expect(server.paths == ["/portfolio/sync", "/portfolio/values", "/portfolio/sync", "/portfolio/values", "/portfolio/values",
                                 "/changes/prices", "/changes/cards", "/changes/prices", "/changes/cards"])
        #expect(server.copies("mira").count == 1)
    }

    @Test func aChangeAloneAsksForNoDays() async throws {
        sevenDays()
        try portfolio.add(card(), version: "normal")
        try await phone.engine.sync(.portfolio)
        #expect(try asked == 0 && portfolio.days().isEmpty)
    }

    @Test func theyAreOneUsersOwn() async throws {
        sevenDays()
        server.work("theo", [day(1, 999)])
        let theirs = try Phone(server, user: "theo")
        try await sync()
        try await theirs.engine.sync(.everything)
        #expect(try values == [100, 200, 300, 400, 500, 600, 700])
        #expect(try theirs.portfolio.days().map(\.value) == [999])
        await phone.engine.stop()
        portfolio.close()
        try phone.store.signOut(phone.connection)
        server.change { $0.keys["next"] = "theo" }
        let account = try phone.store.signIn(ServerSession(key: "next", user: ServerUser(id: "theo", username: "theo")), to: server.address)
        #expect(try phone.store.portfolio(of: account).days().isEmpty)
    }

    @Test func storedDaysAreReadAsIfTheyHadCome() throws {
        let days = [PortfolioDay(day: Day(number: 1), value: 5, fromPrices: nil), PortfolioDay(day: Day(number: 2), value: 7, fromPrices: 1)]
        try portfolio.store(days)
        #expect(try portfolio.days() == days)
        try portfolio.store([days[1]])
        #expect(try portfolio.days() == [days[1]])
    }

    @Test func opensAVersion3Database() async throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        try fixture("v3.sqlite").write(to: url)
        try Data().write(to: URL(filePath: url.path + "-wal")) // as the app leaves it
        let database = try PortfolioDatabase(url: url, owner: "mira")
        #expect(try database.entries().map(\.card.id) == ["en/sv01-004", "en/sv01-003", "en/sv01-001"])
        #expect(try database.entries()[2].copies.map(\.condition) == ["played", "near-mint"])
        #expect(try database.days() == [PortfolioDay(day: Day("2030-06-13")!, value: 900, fromPrices: nil),
                                        PortfolioDay(day: Day("2030-06-14")!, value: 1250, fromPrices: 50),
                                        PortfolioDay(day: Day("2030-06-15")!, value: 1810, fromPrices: 60)])
        #expect(try await ValueFeed(portfolio: database).cursor() == "1.1.~")
        #expect(try database.unsent() == 3)
        let request = try await database.nextRequest()
        #expect(request.cursor == "1.8.~" && request.changes.map(\.type) == [.add, .change, .remove])
    }

    @Test func opensAVersion4Database() async throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        try fixture("v4.sqlite").write(to: url)
        try Data().write(to: URL(filePath: url.path + "-wal")) // as the app leaves it
        let database = try PortfolioDatabase(url: url, owner: "mira")
        #expect(try database.entries().map(\.card.id) == ["en/sv01-004", "en/sv01-003", "en/sv01-001"])
        #expect(try database.days().map(\.value) == [900, 1250, 1810])
        #expect(try database.unsent() == 3)
        let cards = try database.tradeCards()
        #expect(cards.map(\.card.id) == ["en/sv08.5-074", "en/sv01-001"] && cards.map(\.side) == [.theirs, .ours])
        #expect(cards.map(\.version) == ["normal", "normal"] && cards.map(\.condition) == ["", "played"])
        #expect(cards.map(\.versionChosen) == [false, true] && cards.map(\.numberOnly) == [true, false] && cards.map(\.place) == [2, 1])
        let played = try database.entries()[2].copies[0].id
        #expect(cards.map(\.copy) == [nil, played])
        let request = try await database.nextRequest()
        #expect(request.cursor == "1.8.~" && request.changes.map(\.type) == [.add, .change, .remove])
        #expect(try database.entries().flatMap(\.copies).allSatisfy { $0.grading == nil } && cards.allSatisfy { $0.grading == nil })
        #expect(try database.gradingCompanies().isEmpty)
        #expect(try database.entries().map(\.quantity) == [1, 1, 2] && database.shares().percent.count == 7)
    }

    @Test func opensAVersion5Database() async throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        try fixture("v5.sqlite").write(to: url)
        try Data().write(to: URL(filePath: url.path + "-wal")) // as the app leaves it
        let database = try PortfolioDatabase(url: url, owner: "mira")
        let entries = try database.entries()
        #expect(entries.map(\.card.id) == ["en/sv01-004", "en/sv01-003", "en/sv01-001", "en/sv01-005"])
        let moss = Grading(company: "moss", grade: "9", number: "00000123"), cove = Grading(company: "cove", grade: "9", number: "ABC00042")
        #expect(entries.map { $0.copies.map(\.grading) } == [[nil], [cove], [nil, nil], [moss]])
        #expect(entries[1].copies[0].condition == "good" && entries[3].copies[0].condition == "good")
        #expect(try database.gradingCompanies().map(\.code) == ["moss", "cove"])
        #expect(try database.gradingCompanies()[0].grade("10")?.title == "Gem Mint")
        #expect(try database.days().map(\.value) == [900, 1250, 1810])
        #expect(try database.shares().percent.count == 7)
        let cards = try database.tradeCards()
        #expect(cards.map(\.card.id) == ["en/sv01-005", "en/sv08.5-074", "en/sv01-001"])
        #expect(cards.map(\.grading) == [moss, nil, nil] && cards[0].copy == entries[3].copies[0].id)
        #expect(try database.unsent() == 3)
        let request = try await database.nextRequest()
        #expect(request.cursor == "1.8.~" && request.changes.map(\.type) == [.add, .change, .remove, .change])
        #expect(request.changes.map(\.grading) == [nil, nil, nil, GradingChange(cove)])
    }

    @Test func opensAVersion6Database() async throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        try fixture("v6.sqlite").write(to: url)
        try Data().write(to: URL(filePath: url.path + "-wal")) // as the app leaves it
        let database = try PortfolioDatabase(url: url, owner: "mira")
        #expect(try database.entries().map(\.card.id) == ["en/sv01-004", "en/sv01-003", "en/sv01-001", "en/sv01-005"])
        let cards = try database.tradeCards()
        #expect(cards.map(\.card.id) == ["en/sv01-006", "en/sv01-005", "en/sv08.5-074", "en/sv01-001"])
        #expect(cards.map(\.stamp) == ["1798675200000", nil, nil, nil] && cards[0].side == .theirs)
        #expect(try database.unsent() == 3)
    }

    @Test func theDaysOfAVersion6DatabaseAreStillThere() async throws {
        let database = try version6 { _ in }
        #expect(try database.days().map(\.value) == [900, 1250, 1810] && database.days().allSatisfy { $0.graded.isEmpty })
        #expect(try database.gradedPrices().isEmpty)
        #expect(try await ValueFeed(portfolio: database).cursor() == "1.1.~")
    }

    /// Was all being fetched again, the app shows what there is until all have come once more.
    @Test func aVersion6DatabaseThatWasFetchingAllAgainShowsItsDaysAndBeginsAgain() async throws {
        let database = try version6 { db in
            try db.execute(sql: "UPDATE feed SET round = 2, fetchingAll = 1, cursor = '2.1.~' WHERE name = 'values'")
            // One of them had come again.
            try db.execute(sql: "UPDATE portfolioDay SET round = 2, value = 950 WHERE value = 900")
        }
        #expect(try database.days().map(\.value) == [950, 1250, 1810])
        let feed = ValueFeed(portfolio: database)
        #expect(try await feed.cursor() == nil)
        func page(_ day: Int, _ value: Int, more: Bool) throws -> ValueFeed.Page {
            try JSONDecoder().decode(ValueFeed.Page.self, from: Data("""
                {"cursor": "\(day)", "more": \(more), "days": [{"day": "2030-06-\(day)", "source": "cardmarket", "currency": "EUR", "value": \(value)}]}
                """.utf8))
        }
        _ = try await feed.save(page(14, 1300, more: true))
        #expect(try database.days().map(\.value) == [950, 1250, 1810])
        #expect(try await feed.save(page(15, 1900, more: false)))
        #expect(try database.days().map(\.value) == [1300, 1900])
    }

    /// The v6 fixture, changed as `change` says before this version opens it.
    private func version6(_ change: (Database) throws -> Void) throws -> PortfolioDatabase {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        try fixture("v6.sqlite").write(to: url)
        let old = try DatabaseQueue(path: url.path)
        try old.write(change)
        try old.close()
        return try PortfolioDatabase(url: url, owner: "mira")
    }

    @Test func opensAVersion7Database() async throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        try fixture("v7.sqlite").write(to: url)
        try Data().write(to: URL(filePath: url.path + "-wal")) // as the app leaves it
        let database = try PortfolioDatabase(url: url, owner: "mira")
        #expect(try database.entries().map(\.card.id) == ["en/sv01-004", "en/sv01-003", "en/sv01-001", "en/sv01-005"])
        #expect(try database.tradeCards().count == 4 && database.unsent() == 3)
        let moss = Grading(company: "moss", grade: "9")
        #expect(try database.gradedPrices()["en/sv01-005", "normal", moss]
            == GradedPrice(key: .init(cardID: "en/sv01-005", version: "normal", company: "moss", grade: "9"), source: "slabsales", currency: "USD",
                           day: Day("2030-06-15")!, amount: 4200))
        #expect(try database.days() == [
            PortfolioDay(day: Day("2030-06-13")!, value: 900, fromPrices: nil),
            PortfolioDay(day: Day("2030-06-14")!, value: 1250, fromPrices: 50),
            PortfolioDay(day: Day("2030-06-15")!, value: 1510, fromPrices: 60,
                         graded: [.init(source: "slabsales", currency: "USD", value: 4200, fromPrices: 0, fromCards: 4200)]),
        ])
        #expect(try await ValueFeed(portfolio: database).cursor() == "g|1.2.~")
        #expect(try await GradedPriceFeed(portfolio: database).cursor() == "1.3.~")
    }

    // MARK: The sample

    @Test(arguments: [1, 3, 30, 365, 2000]) func theSampleHistoryAddsUp(count: Int) throws {
        let database = try SampleData.database(history: count)
        let days = try database.days()
        #expect(days.count == count)
        #expect(days.map(\.day.number) == Array(Day(Date()).number - count + 1...Day(Date()).number))
        #expect(days.first?.fromPrices == nil && days.dropFirst().allSatisfy { $0.fromPrices != nil })
        #expect(days.allSatisfy { $0.value > 0 })
        // What is left of a change is cards.
        let cards = zip(days, days.dropFirst()).map { $1.value - $0.value - $1.fromPrices! }
        #expect(zip(days.dropFirst(), days).allSatisfy { abs($0.fromPrices!) <= $1.value / 70 + 1 })
        // The same as the app adds up.
        let shares = try database.shares(), catalog = try SampleData.catalog(), entries = try database.entries()
        let prices = catalog.prices(entries.map(\.card.id))
        let worth = entries.reduce(0) { sum, entry in
            entry.copies.reduce(sum) { $0 + shares.cents(of: prices[entry.card.id]!.price(for: entry.version)!, condition: $1.condition, graded: $1.grading != nil)! }
        }
        #expect(days.last?.value == worth)
        #expect(SampleData.days(count) == days)
        if count == 3 { #expect(cards.first == 0 && cards.last! > days.last!.value / 50) }
        if count >= 365 {
            #expect(cards[cards.count - 1 - 40] == 184_484)
            #expect(cards[cards.count - 1 - 75] < -days[days.count - 1 - 75].value / 20)
            let lastYear = cards.suffix(364).filter { $0 != 0 }.count
            #expect((8...10).contains(lastYear))
        }
    }

    @Test func theSampleHasNoHistoryUnlessAskedFor() throws {
        #expect(try SampleData.database().days().isEmpty)
    }
}
