import Foundation
import GRDB
import Testing
@testable import KortopiaKit

/// The exchange rates that prices are shown with.
@Suite struct RatesTests {
    let server = PretendServer()
    let phone: Phone

    init() throws {
        phone = try Phone(server)
        server.quote(["DKK": 7.5, "USD": 1.25])
        server.deliver(cards: ["en/sv01-001": "Pineco"], prices: ["en/sv01-001": 100])
    }

    private var catalog: Catalog { phone.catalog }
    private var told: Int { phone.changed.withLock { $0.filter { $0 == .rates }.count } }
    private var kroner: Double? { catalog.rates()?.perEuro("DKK") }
    private var priced: Double? { catalog.prices(["en/sv01-001"])["en/sv01-001"]?.value(for: "normal") }

    private func sync() async throws { try await phone.engine.sync(.everything) }

    @Test func theFirstSyncSavesThemAndSaysSoOnce() async throws {
        #expect(catalog.rates() == nil)
        try await sync()
        #expect(catalog.rates() == ExchangeRates(day: Day("2030-06-14")!, rates: ["DKK": 7.5, "USD": 1.25]))
        #expect(await catalog.currentRates() == catalog.rates())
        #expect(told == 1 && server.change { $0.ratesTags } == [nil])
    }

    @Test func theSameAgainIsNotSentAndTellsNobody() async throws {
        try await sync()
        try await sync()
        let tag = server.change { $0.rates!.tag }
        #expect(server.change { $0.ratesTags } == [nil, tag])
        #expect(told == 1 && kroner == 7.5)
    }

    @Test func newRatesAreSavedAndTold() async throws {
        try await sync()
        server.quote(["DKK": 7.4, "USD": 1.3], day: "2030-06-17")
        try await sync()
        #expect(kroner == 7.4 && catalog.rates()?.day == Day("2030-06-17") && told == 2)
    }

    @Test(arguments: ["no_rates", "not_found"])
    func aServerWithoutThemKeepsTheOldAndIsNoError(code: String) async throws {
        try await sync()
        // "not_found" is a server from before it had rates.
        server.change { $0.rates = nil; $0.trouble = [.slow(.zero), .status(404, code)] }
        try await sync()
        #expect(kroner == 7.5 && told == 1)
    }

    @Test func aServerThatNeverHadThemIsNoError() async throws {
        server.change { $0.rates = nil }
        try await sync()
        #expect(catalog.rates() == nil && told == 0 && priced == 1)
    }

    @Test(arguments: [
        #"{"day": "soon", "base": "EUR", "rates": {"DKK": 7}}"#,
        #"{"day": "2030-06-17", "base": "USD", "rates": {"DKK": 7}}"#,
        "<html>",
    ])
    func anAnswerThatCannotBeReadKeepsTheOldAndTheRestStillComes(answer: String) async throws {
        try await sync()
        server.deliver(prices: ["en/sv01-001": 200])
        server.change { $0.trouble = [.slow(.zero), .answer(200, answer)] }
        await #expect(throws: ServerError.unreadable) { try await sync() }
        #expect(kroner == 7.5 && told == 1 && priced == 2)
        #expect(server.paths.suffix(2) == ["/changes/prices", "/changes/cards"])
    }

    @Test func ratesThatMakeNoSenseAreLeftOut() async throws {
        server.change { $0.rates = (#"{"day": "2030-06-14", "base": "USD", "rates": {"EUR": 0.8, "DKK": 6, "SEK": 0, "NOK": -1}}"#, "\"a\"") }
        try await sync()
        #expect(catalog.rates()?.rates.keys.sorted() == ["DKK", "EUR", "USD"])
        #expect(kroner == 7.5 && catalog.rates()?.perEuro("USD") == 1.25 && catalog.rates()?.perEuro("SEK") == nil)
    }

    @Test func offlineKeepsThem() async throws {
        try await sync()
        server.change { $0.trouble = [.noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await sync() }
        #expect(kroner == 7.5 && told == 1)
    }

    @Test func theyAreThereWhenTheFileIsOpenedAgain() async throws {
        let folder = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let catalog = try Catalog(folder: folder)
        #expect(try await catalog.save(SampleData.rates, tag: "\"a\""))
        #expect(try await !catalog.save(SampleData.rates, tag: "\"b\""))
        catalog.close()
        let again = try Catalog(folder: folder)
        #expect(again.rates() == SampleData.rates)
        #expect(try await again.ratesAndTag().tag == "\"b\"")
    }

    /// Without it they would never be sent again.
    @Test func ratesThatCannotBeReadHaveNoTag() async throws {
        try await sync()
        try await catalog.db.write { try $0.execute(sql: "UPDATE rates SET answer = 'x'") }
        #expect(try await catalog.ratesAndTag().tag == nil)
        try await sync()
        #expect(kroner == 7.5 && told == 2)
    }

    @Test func aFileFromBeforeThemKeepsItsPricesAndGetsTheTable() async throws {
        let folder = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let catalog = try Catalog(folder: folder)
        try catalog.store(CardPrices(cardID: "en/sv01-001", prices: [VersionPrice(version: "normal", eur: 3)]))
        try await catalog.db.write { db in
            try db.drop(table: "rates")
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'rates'")
        }
        catalog.close()
        let again = try Catalog(folder: folder)
        #expect(again.prices(["en/sv01-001"])["en/sv01-001"]?.value(for: "normal") == 3 && again.rates() == nil)
        try again.store(SampleData.rates)
        #expect(again.rates() == SampleData.rates)
    }

    @Test func theyAreAskedForAfterThePortfolioAndBeforeTheRest() async throws {
        try await sync()
        #expect(server.paths == ["/portfolio/sync", "/rates", "/portfolio/values", "/changes/prices", "/changes/cards"])
    }

    @Test func aChangeMadeWhileTheyComeIsSentBeforeTheRest() async throws {
        let phone = phone
        server.change {
            $0.trouble = [.slow(.zero), .meanwhile {
                try phone.portfolio.add(card(), version: "normal")
                Task { try? await phone.engine.sync(.portfolio) }
                try await Task.sleep(for: .milliseconds(200)) // until the engine has heard of it
            }]
        }
        try await sync()
        #expect(server.paths == ["/portfolio/sync", "/rates", "/portfolio/sync", "/portfolio/values", "/changes/prices", "/changes/cards"])
        #expect(server.copies("mira").count == 1)
    }

    /// They are with the server's prices, which stay when somebody signs out.
    @Test func theNextUserOfTheServerHasThem() async throws {
        let account = phone.connection.account
        let folder = phone.store.catalogFolder(of: account.server)
        let catalog = try Catalog(folder: folder)
        let engine = SyncEngine(server: phone.connection, portfolio: nil, catalog: catalog) { _ in }
        try await engine.sync(.everything)
        catalog.close()
        try phone.store.signOut(phone.connection)
        #expect(try Catalog(folder: folder).rates()?.perEuro("DKK") == 7.5)
    }
}
