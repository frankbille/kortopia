import Foundation
import GRDB
import Testing
import os
@testable import KortopiaKit

/// The server's cards and prices on the phone.
@Suite struct CatalogTests {
    let server = PretendServer()
    let phone: Phone
    let engine: SyncEngine

    init() throws {
        let phone = try Phone(server)
        self.phone = phone
        engine = SyncEngine(server: phone.connection, portfolio: nil, catalog: phone.catalog) { data in phone.changed.withLock { $0.append(data) } }
    }

    private var catalog: Catalog { phone.catalog }
    private var changed: [SyncedData] { phone.changed.withLock { $0 } }
    private let ids = (1...7).map { "en/sv01-00\($0)" }
    private var names: [String] { catalog.set("en/sv01")?.cards.map(\.name) ?? [] }
    private var priced: [String: Double] { catalog.prices(ids).compactMapValues { $0.value(for: "normal") } }
    private func deliverSeven() {
        server.deliver(cards: Dictionary(uniqueKeysWithValues: ids.map { ($0, "Pineco") }),
                       prices: Dictionary(uniqueKeysWithValues: ids.map { ($0, 100) }))
    }

    @Test func theFirstSyncComesInPages() async throws {
        deliverSeven()
        server.change { $0.pageSize = 3 }
        #expect(!catalog.isComplete(.cards) && !catalog.isComplete(.prices))
        try await engine.sync(.everything)
        // English is all there before the other languages begin.
        let english: [String] = Array(repeating: "prices en", count: 3) + Array(repeating: "cards en", count: 3)
        #expect(server.asked == english + ["prices ja,zh-tw,zh-cn", "cards ja,zh-tw,zh-cn"])
        #expect(names.count == 7 && priced.count == 7)
        #expect(catalog.isComplete(.cards) && catalog.isComplete(.prices))
        #expect(changed == [.prices, .cards, .prices, .cards])
        #expect(catalog.card("en/sv01-001")?.number == "001/198")
        #expect(catalog.prices(ids)["en/sv01-001"]?.day == "2026-12-28")
    }

    @Test func nothingNewTellsNobody() async throws {
        deliverSeven()
        try await engine.sync(.everything)
        try await engine.sync(.everything)
        #expect(server.paths.count == 8)
        #expect(changed == [.prices, .cards, .prices, .cards])
    }

    @Test func changedAndRemovedCardsAndPrices() async throws {
        deliverSeven()
        try await engine.sync(.everything)
        server.deliver(cards: ["en/sv01-001": "Forretress", "en/sv01-002": String?.none], prices: ["en/sv01-001": 250, "en/sv01-002": Int?.none])
        try await engine.sync(.everything)
        #expect(catalog.card("en/sv01-001")?.name == "Forretress" && catalog.card("en/sv01-002") == nil && names.count == 6)
        #expect(priced["en/sv01-001"] == 2.5 && priced["en/sv01-002"] == nil && priced.count == 6)
        #expect(changed.dropFirst(4) == [.prices, .cards])
    }

    @Test func aSyncThatIsCutOffGoesOnFromWhereItWas() async throws {
        deliverSeven()
        server.change { $0.pageSize = 3; $0.trouble = [.slow(.zero), .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await engine.sync(.everything) }
        #expect(priced.count == 3 && names.isEmpty && !catalog.isComplete(.prices))
        try await engine.sync(.everything)
        #expect(server.paths.count == 9) // not the first page again: two, then two of prices, three of cards and two more
        #expect(priced.count == 7 && names.count == 7 && catalog.isComplete(.prices))
    }

    @Test func whatCameBeforeACutIsAnnounced() async throws {
        deliverSeven()
        server.change { $0.pageSize = 3; $0.trouble = [.slow(.zero), .noAnswer] }
        try? await engine.sync(.everything)
        #expect(changed == [.prices])
    }

    /// The app asks for everything again when the change comes while everything is on its way.
    @Test(arguments: [SyncEngine.Scope.portfolio, .everything])
    func aChangeMadeWhileManyCardsComeIsSentInBetween(scope: SyncEngine.Scope) async throws {
        deliverSeven()
        let phone = phone
        server.change {
            $0.pageSize = 3
            $0.trouble = [.slow(.zero), .slow(.zero), .meanwhile {
                try phone.portfolio.add(card(), version: "normal")
                Task { try? await phone.engine.sync(scope) }
                try await Task.sleep(for: .milliseconds(200)) // until the engine has heard of it
            }]
        }
        try await phone.engine.sync(.everything)
        #expect(server.paths == ["/portfolio/sync", "/portfolio/values", "/changes/prices", "/portfolio/sync", "/changes/prices", "/changes/prices",
                                 "/changes/cards", "/changes/cards", "/changes/cards", "/changes/prices", "/changes/cards"]
            + (scope == .everything ? ["/portfolio/sync", "/portfolio/values", "/changes/prices", "/changes/cards", "/changes/prices", "/changes/cards"] : []))
        #expect(server.copies("mira").count == 1)
    }

    @Test func startingOverKeepsWhatWasThereUntilAllHasCome() async throws {
        deliverSeven()
        try await engine.sync(.everything)
        // The server is put back: 007 isn't there, and nothing says that it was removed.
        server.deliver(cards: ["en/sv01-001": "Forretress"], prices: ["en/sv01-001": 250])
        server.change { $0.epoch += 1; $0.pageSize = 3; $0.cards.removeAll { $0.id == ids[6] }; $0.prices.removeAll { $0.id == ids[6] } }
        // Prices: 410 and two pages. Cards: 410, one page, and then nothing.
        server.change { $0.trouble = Array(repeating: .slow(.zero), count: 5) + [.noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await engine.sync(.everything) }
        #expect(priced.count == 6 && priced[ids[6]] == nil)
        #expect(names.count == 7 && catalog.card(ids[6]) != nil && catalog.isComplete(.cards))
        let requests = server.paths.count
        try await engine.sync(.everything)
        // One of prices and the last page of cards, then both of the other languages, whose cursors are no good either.
        #expect(server.paths.count - requests == 6)
        #expect(names.count == 6 && catalog.card(ids[6]) == nil && catalog.card("en/sv01-001")?.name == "Forretress")
    }

    @Test func whatHasNotComeAgainIsOnlyRemovedFromTheSameLanguages() async throws {
        let cards = ["en/sv01-001", "en/sv01-002", "ja/sv01-001", "ja/sv01-002", "zh-tw/sv01-001"]
        server.deliver(cards: Dictionary(uniqueKeysWithValues: cards.map { ($0, "Pineco") }),
                       prices: Dictionary(uniqueKeysWithValues: cards.map { ($0, 100) }))
        try await engine.sync(.everything)
        func there() -> [String] { cards.filter { catalog.card($0) != nil } }
        func pricedCards() -> [String] { catalog.prices(cards).keys.sorted() }
        #expect(there() == cards && pricedCards() == cards)
        let gone = ["en/sv01-002", "ja/sv01-002"]
        server.change { state in
            state.epoch += 1
            state.cards.removeAll { gone.contains($0.id) }
            state.prices.removeAll { gone.contains($0.id) }
            // English comes again, and then nothing: 410 and a page of each.
            state.trouble = Array(repeating: .slow(.zero), count: 4) + [.noAnswer]
        }
        await #expect(throws: ServerError.noAnswer) { try await engine.sync(.everything) }
        let english = cards.filter { $0 != "en/sv01-002" }
        #expect(there() == english && pricedCards() == english)
        try await engine.sync(.everything)
        let left = cards.filter { !gone.contains($0) }
        #expect(there() == left && pricedCards() == left)
        #expect(["en", "ja", "zh-tw"].allSatisfy { catalog.set("\($0)/sv01") != nil })
    }

    @Test func startingOverCanBeCutOffBeforeItsFirstPage() async throws {
        deliverSeven()
        try await engine.sync(.everything)
        server.change { $0.epoch += 1; $0.prices.removeLast(); $0.trouble = [.slow(.zero), .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await engine.sync(.everything) }
        #expect(priced.count == 7 && names.count == 7)
        try await engine.sync(.everything)
        #expect(priced.count == 6 && names.count == 7)
    }

    // MARK: Pages as they are written

    private func cardPage(_ cursor: String, more: Bool, sets: String = "", cards: String = "") -> PretendServer.Trouble {
        .answer(200, #"{"cursor": "\#(cursor)", "more": \#(more), "sets": [\#(sets)], "cards": [\#(cards)], "removedSets": [], "removedCards": [], "new": {}}"#)
    }

    private func pricePage(_ rows: [(card: String, source: String, currency: String, amounts: String)]) -> PretendServer.Trouble {
        let prices = rows.map { #"{"card": "\#($0.card)", "version": "normal", "source": "\#($0.source)", "currency": "\#($0.currency)", "new": 1\#($0.amounts)}"# }
        return .answer(200, """
            {"cursor": "p", "more": false, "new": [1], "prices": [\(prices.joined(separator: ","))],
             "sources": [{"source": "cardmarket", "currency": "EUR", "day": "2026-12-28", "new": 1}, {"source": "other", "currency": "EUR", "day": "2026-12-01"},
                         {"source": "tcgplayer", "currency": "USD", "day": "2026-12-27"}]}
            """)
    }

    @Test func aCardCanComeBeforeItsSet() async throws {
        let card = #"{"id": "en/sv01-001", "set": "en/sv01", "name": "Pineco", "number": "001", "versions": ["normal"], "images": {}}"#
        server.change { $0.trouble = [.slow(.zero), cardPage("a", more: true, cards: card), .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await engine.sync(.everything) }
        #expect(catalog.card("en/sv01-001")?.setName == "sv01")
        #expect(catalog.card("en/sv01-001")?.number == "#001")
        #expect(catalog.set("en/sv01") == nil)
        let set = #"{"id": "en/sv01", "name": "Scarlet & Violet", "official": 198}"#
        server.change { $0.trouble = [.slow(.zero), cardPage("b", more: false, sets: set)] }
        try await engine.sync(.everything)
        #expect(catalog.card("en/sv01-001")?.setName == "Scarlet & Violet")
        #expect(catalog.card("en/sv01-001")?.number == "001/198")
        #expect(catalog.set("en/sv01")?.releaseDate == nil)
    }

    @Test func unknownFieldsAreIgnoredAndOddIdsKept() async throws {
        let card = #"{"id": "en/odd-%3F", "set": "en/odd", "name": "Unown", "number": "?", "versions": ["holo", "new-kind"], "rarity": "?", "images": {"large": "L", "huge": "H"}}"#
        let set = #"{"id": "en/odd", "name": "Odd", "releaseDate": "2030-03-01", "official": null, "series": {"id": 1}}"#
        server.change { $0.trouble = [pricePage([("en/odd-%3F", "cardmarket", "EUR", #", "market": 5"#)]), cardPage("a", more: false, sets: set, cards: card)] }
        try await engine.sync(.everything)
        #expect(catalog.card("en/odd-%3F") == SavedCard(id: "en/odd-%3F", name: "Unown", number: "#?", setID: "odd", setName: "Odd", versions: ["holo", "new-kind"]))
        #expect(catalog.pictures("en/odd-%3F") == CardPictures(small: nil, large: "L"))
        #expect(catalog.prices(["en/odd-%3F"])["en/odd-%3F"]?.value(for: "normal") == 0.05)
    }

    @Test func onlyEuroIsShownCardmarketFirstAndAllIsKept() async throws {
        server.change { $0.trouble = [pricePage([
            ("en/a", "other", "EUR", #", "market": 999"#), ("en/a", "cardmarket", "EUR", #", "market": 1250, "low": 7"#),
            ("en/a", "tcgplayer", "USD", #", "market": 1"#), ("en/b", "tcgplayer", "USD", #", "market": 300"#),
            ("en/c", "other", "EUR", #", "low": 40"#),
        ])] }
        try await engine.sync(.everything)
        let prices = catalog.prices(["en/a", "en/b", "en/c"])
        #expect(prices["en/a"] == CardPrices(cardID: "en/a", day: "2026-12-28", prices: [VersionPrice(version: "normal", eur: 12.5, eurLow: 0.07)]))
        #expect(prices["en/b"] == nil)
        #expect(prices["en/c"] == CardPrices(cardID: "en/c", day: "2026-12-01", prices: [VersionPrice(version: "normal", eurLow: 0.4)]))
        #expect(prices["en/c"]?.value(for: "normal") == 0.4)
        #expect(try await catalog.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM price") } == 5)
    }

    @Test(arguments: [("001", 198, "001/198"), ("5", 30, "5/030"), ("044", 0, "#044"), ("TG05", 30, "#TG05"), ("120", 1025, "120/1025")])
    func numbersAreShownAsOnTheCard(number: String, official: Int, shown: String) throws {
        let catalog = Catalog.inMemory()
        try catalog.store(CatalogSet(id: "en/x", name: "X", releaseDate: nil, official: official,
                                     cards: [SavedCard(id: "en/x-1", name: "A", number: "#\(number)", setID: "x", setName: "X", versions: [])]))
        #expect(catalog.card("en/x-1")?.number == shown)
    }

    // MARK: The file

    private let folder = temporaryDirectory()
    private var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted() ?? [] }

    @Test func aDamagedFileIsReplacedAndAnOldVersionsFilesDeleted() throws {
        for name in ["catalog-0.sqlite", "catalog-0.sqlite-wal", "other"] { try Data("old".utf8).write(to: folder.appending(path: name)) }
        try Data(String(repeating: "broken ", count: 1000).utf8).write(to: folder.appending(path: "catalog-1.sqlite"))
        let catalog = try Catalog(folder: folder)
        try catalog.store(CardPrices(cardID: "en/a", prices: [VersionPrice(version: "normal", eur: 1)]))
        #expect(catalog.prices(["en/a"]).count == 1)
        #expect(files.filter { !$0.hasPrefix("catalog-1.sqlite") } == ["other"])
        catalog.close()
        #expect(try Catalog(folder: folder).prices(["en/a"]).count == 1)
    }

    @Test func readingDoesNotWaitForAPageBeingWritten() throws {
        let catalog = try Catalog(folder: folder)
        try catalog.store(CardPrices(cardID: "en/a", prices: [VersionPrice(version: "normal", eur: 1)]))
        let inside = DispatchSemaphore(value: 0), read = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let readInTime = OSAllocatedUnfairLock(initialState: false)
        Thread.detachNewThread {
            try? catalog.db.write { db in
                try db.execute(sql: "DELETE FROM price")
                inside.signal()
                // Only a reader that waits for this write lets the time run out.
                let inTime = read.wait(timeout: .now() + 5) == .success
                readInTime.withLock { $0 = inTime }
            }
            done.signal()
        }
        inside.wait()
        #expect(catalog.prices(["en/a"]).count == 1) // as it was
        read.signal()
        done.wait()
        #expect(readInTime.withLock { $0 })
        #expect(catalog.prices(["en/a"]).isEmpty)
    }
}
