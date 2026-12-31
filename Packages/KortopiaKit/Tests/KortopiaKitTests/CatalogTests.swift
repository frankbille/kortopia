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
        let set = #"{"id": "en/odd", "name": "Odd", "releaseDate": "2030-03-01", "official": null, "unknown": {"id": 1}}"#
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

    // MARK: Series and other names

    @Test func seriesAndNamesComeWithTheCards() async throws {
        let catalog = Catalog.inMemory()
        _ = try await CardFeed(catalog: catalog, languages: ["en"]).save(.init(
            cursor: "c", more: false,
            sets: [.init(id: "en/sv01", name: "Scarlet & Violet", releaseDate: "2023-03-31", official: 198,
                         series: "Scarlet & Violet", names: ["ja": "スカーレット・バイオレット"])],
            cards: [.init(id: "en/sv01-001", set: "en/sv01", name: "Pineco", number: "001", versions: ["normal"],
                          images: .init(small: nil, large: nil), names: ["ja": "松かさ"])],
            removedSets: [], removedCards: []))
        // A set without them, as from a server that doesn't send them.
        _ = try await CardFeed(catalog: catalog, languages: ["en"]).save(.init(
            cursor: "d", more: false,
            sets: [.init(id: "en/svp", name: "SVP", releaseDate: nil, official: nil)],
            cards: [.init(id: "en/svp-001", set: "en/svp", name: "Eevee", number: "001", versions: ["normal"], images: .init(small: nil, large: nil))],
            removedSets: [], removedCards: []))
        let set = catalog.set("en/sv01")
        #expect(set?.series == "Scarlet & Violet" && set?.names == ["ja": "スカーレット・バイオレット"])
        #expect(catalog.set("en/svp")?.series == nil && catalog.set("en/svp")?.names == [:])
        let infos = catalog.setInfos().sorted { $0.id < $1.id }
        #expect(infos.map(\.id) == ["en/sv01", "en/svp"] && infos[0].cards == 1 && infos[0].series == "Scarlet & Violet")
        #expect(infos[0].names == ["ja": "スカーレット・バイオレット"] && infos[1].series == nil && infos[1].names == [:])
        let found = await catalog.allCardsForSearch()
        #expect(found.count == 2)
        let pineco = found.first { $0.card.id == "en/sv01-001" }
        #expect(pineco?.series == "Scarlet & Violet" && pineco?.names == ["松かさ"] && pineco?.setNames == ["スカーレット・バイオレット"])
        let eevee = found.first { $0.card.id == "en/svp-001" }
        #expect(eevee?.series == nil && eevee?.names == [] && eevee?.setNames == [])
    }

    /// An app that is updated keeps all of what it had, and the cards come again to fill the new columns.
    @Test func opensACatalogFromBeforeSeriesAndNames() async throws {
        let folder = temporaryDirectory()
        try fixture("catalog-before-series.sqlite").write(to: folder.appending(path: "catalog-1.sqlite"))
        let catalog = try Catalog(folder: folder)
        // All of it is still there, and everything has come, as before.
        #expect(try await catalog.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM card") } == 290)
        #expect(catalog.setInfos().count == 9)
        #expect(catalog.card("en/sv01-001")?.name == "Pebblit 1" && catalog.card("en/sv01-001")?.number == "001/040")
        #expect(catalog.prices(["en/sv01-001"])["en/sv01-001"]?.value(for: "normal") == 1.23)
        #expect(catalog.rates()?.rates["DKK"] == 7.46)
        #expect(catalog.isComplete(.cards) && catalog.isComplete(.prices))
        // Both lots of the cards start over, so that the new columns are filled. The prices don't, and `complete` stays:
        // the new columns are only for the search, and all of it goes on being shown, found and scanned meanwhile.
        let feed = try await catalog.db.read { db in
            try Row.fetchAll(db, sql: "SELECT name, cursor, round, fetchingAll, complete FROM feed ORDER BY name").map {
                "\($0["name"] as String)|\($0["cursor"] as String? ?? "-")|\($0["round"] as Int)|\($0["fetchingAll"] as Bool)|\($0["complete"] as Bool)"
            }
        }
        #expect(feed == ["cards|-|3|true|true", "cards-other|-|2|true|true", "prices|p-en|1|false|true", "prices-other|p-ja|1|false|true"])
        // The new columns are empty until the cards come again, and the search finds what it found before.
        #expect(catalog.setInfos().allSatisfy { $0.series == nil && $0.names.isEmpty })
        let before = await catalog.allCardsForSearch()
        #expect(before.count == 290 && before.allSatisfy { $0.series == nil && $0.names.isEmpty && $0.setNames.isEmpty })
        // As the cards come again, the new columns are filled, on top of what is there.
        _ = try await CardFeed(catalog: catalog, languages: ["en"]).save(.init(
            cursor: "c2", more: true,
            sets: [.init(id: "en/sv01", name: "Scarlet & Violet", releaseDate: "2023-03-31", official: 40,
                         series: "Scarlet & Violet", names: ["ja": "スカーレット・バイオレット"])],
            cards: [.init(id: "en/sv01-001", set: "en/sv01", name: "Pebblit 1", number: "001", versions: ["normal", "reverse"],
                          images: .init(small: "s1", large: "l1"), names: ["ja": "松かさ"])],
            removedSets: [], removedCards: []))
        #expect(catalog.set("en/sv01")?.series == "Scarlet & Violet")
        #expect(catalog.set("en/sv02")?.series == nil) // not come again yet
        let after = await catalog.allCardsForSearch()
        #expect(after.count == 290) // nothing lost meanwhile
        let one = after.first { $0.card.id == "en/sv01-001" }
        #expect(one?.series == "Scarlet & Violet" && one?.names == ["松かさ"] && one?.setNames == ["スカーレット・バイオレット"])
        let two = after.first { $0.card.id == "en/sv01-002" }
        #expect(two?.series == "Scarlet & Violet" && two?.names == []) // the set came again, the card not yet
        #expect(after.first { $0.card.id == "en/sv02-001" }?.series == nil)
        catalog.close()
    }

    /// A search while the sync writes: every read sees all of one page or all of the next, and never waits for the write.
    @Test func theSearchReadsWhileAPageIsWritten() async throws {
        let catalog = try Catalog(folder: temporaryDirectory())
        let sets = (0..<10).map { CardFeed.Page.CardSet(id: "en/s\($0)", name: "Set \($0)", releaseDate: "2030-01-01", official: 200) }
        let cards = (0..<2000).map { index in
            CardFeed.Page.Card(id: "en/s\(index / 200)-\(String(format: "%03d", index % 200 + 1))", set: "en/s\(index / 200)",
                               name: "Pebblit \(index)", number: String(format: "%03d", index % 200 + 1), versions: ["normal"],
                               images: .init(small: nil, large: nil))
        }
        let writing = Task { try await CardFeed(catalog: catalog, languages: ["en"]).save(.init(cursor: "c", more: false, sets: sets, cards: cards,
                                                                                                 removedSets: [], removedCards: [])) }
        var counts: [Int] = []
        for _ in 0..<200 {
            counts.append(await catalog.allCardsForSearch().count)
            counts.append(catalog.setInfos().count)
            if counts.last == 2000 || counts[counts.count - 2] == 2000 { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        try await writing.value
        // One transaction: a read sees before or after, never half of it, and never an error.
        #expect(counts.allSatisfy { [0, 10, 2000].contains($0) })
        #expect(await catalog.allCardsForSearch().count == 2000 && catalog.setInfos().count == 10)
        catalog.close()
    }
}
