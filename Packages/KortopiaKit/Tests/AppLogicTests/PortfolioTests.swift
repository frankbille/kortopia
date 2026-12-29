import CardScanner
import Foundation
import GRDB
import KortopiaKit
import Testing
@testable import AppLogic

struct PortfolioChanges {
    @Test func addingIsSavedAndCounted() throws {
        let database = try PortfolioDatabase.inMemory(), owned = portfolio(database)
        let scan = UUID()
        #expect(owned.add(card(), version: "normal", scan: scan))
        owned.add(card(), version: "normal")
        owned.add(card(), version: "reverse")
        #expect(owned.additions.map(\.scan) == [scan] && owned.additions.map(\.cardID) == ["en/sv01-001"])
        #expect(owned.additions.map(\.version) == ["normal"])
        #expect(owned.owned("en/sv01-001") == ["normal": 2, "reverse": 1])
        #expect(try database.entries().map(\.quantity).sorted() == [1, 2])
        #expect(owned.entries.first?.card.number == "001/198")
        #expect(portfolio(database).entries == owned.entries)
    }

    @Test func undoTakesAwayOneCopy() {
        let owned = portfolio(), scan = UUID()
        owned.add(card(), version: "normal", scan: scan)
        owned.add(card(), version: "normal", scan: scan)
        #expect(!owned.undo(scan: UUID(), version: "normal"))
        #expect(!owned.undo(scan: scan, version: "reverse"))
        #expect(owned.undo(scan: scan, version: "normal"))
        #expect(owned.owned(card().id) == ["normal": 1])
        #expect(owned.undo(scan: scan, version: "normal"))
        #expect(owned.entries.isEmpty)
        #expect(!owned.undo(scan: scan, version: "normal"))
    }

    @Test func quantityVersionAndRemove() {
        let owned = portfolio()
        owned.add(card(), version: "normal")
        owned.add(card(), version: "reverse")
        func normal() -> PortfolioEntry { owned.entries.first { $0.version == "normal" }! }
        #expect(owned.setQuantity(3, of: normal()))
        let merged = owned.changeVersion(of: normal(), to: "reverse")
        #expect(merged?.quantity == 4)
        #expect(owned.entries.count == 1)
        #expect(owned.remove(owned.entries[0]))
        #expect(owned.entries.isEmpty)
    }

    @Test func anEntryIsFoundAfterItsVersionChanged() {
        let owned = portfolio(), versions = ["normal", "reverse", "holo"]
        for version in versions { owned.add(card(versions: versions), version: version) }
        let ids = versions.map { version in owned.entries.first { $0.version == version }!.id }
        #expect(owned.current(ids[0])?.version == "normal")
        // Into one that was there, twice, and then to a version that wasn't.
        _ = owned.changeVersion(of: owned.current(ids[0])!, to: "reverse")
        _ = owned.changeVersion(of: owned.current(ids[0])!, to: "holo")
        _ = owned.changeVersion(of: owned.current(ids[0])!, to: "normal")
        #expect(owned.entries.map(\.quantity) == [3])
        for id in ids { #expect(owned.current(id) == owned.entries[0]) }
        owned.remove(owned.entries[0])
        for id in ids { #expect(owned.current(id) == nil) }
        #expect(owned.current(PortfolioEntry.ID(cardID: "en/sv01-002", version: "normal")) == nil)
    }

    @Test(arguments: [PortfolioError.newerVersion, .damaged, .anotherUser])
    func withoutADatabaseNothingLooksSaved(error: PortfolioError) {
        let owned = Portfolio(catalog: .inMemory()) { throw error }
        #expect(owned.problem == (error == .newerVersion ? .newerVersion : error == .damaged ? .damaged : .unreadable))
        #expect(!owned.available)
        #expect(!owned.add(card(), version: "normal", scan: UUID()))
        #expect(owned.saveFailed)
        #expect(owned.entries.isEmpty)
        #expect(owned.additions.isEmpty)
    }

    @Test func aFailedWriteIsReported() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "AppLogicTests-\(UUID().uuidString)/p.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let database = try PortfolioDatabase(url: url, owner: "me")
        // A rule added from outside makes every insert fail.
        try DatabaseQueue(path: url.path).write { try $0.execute(sql: "CREATE TRIGGER no BEFORE INSERT ON copy BEGIN SELECT RAISE(ABORT, 'no'); END") }
        let owned = portfolio(database)
        #expect(!owned.add(card(), version: "normal", scan: UUID()))
        #expect(owned.saveFailed)
        #expect(owned.entries.isEmpty)
        #expect(owned.additions.isEmpty)
    }
}

struct PortfolioReading {
    func filled() throws -> Portfolio {
        let owned = portfolio(try SampleData.database(), catalog: try SampleData.catalog())
        owned.prices.load(owned.entries.map(\.card.id))
        return owned
    }

    @Test func totals() throws {
        let owned = portfolio()
        owned.add(card(), version: "normal")
        owned.add(card(), version: "normal")
        #expect(owned.totals == Portfolio.Totals(value: 0, cards: 2, unpriced: 2))
        let sample = try filled()
        #expect(sample.totals.cards == 29)
        #expect(sample.totals.unpriced == 0)
        #expect(sample.totals.value > 3000)
    }

    @Test func theTotalIsInKronerOnlyInDenmark() throws {
        let owned = portfolio(catalog: try catalog(prices: [
            "en/sv01-001": [euro(100)],
            "en/sv01-002": [euro(nil, low: 10, "reverse")],
            "en/sv01-003": [euro(nil)],
        ]))
        for (ref, version, copies) in [("sv01-001", "normal", 2), ("sv01-002", "reverse", 1), ("sv01-003", "normal", 3)] {
            for _ in 0..<copies { _ = owned.add(card(ref), version: version) }
        }
        let totals = owned.totals
        #expect(totals == Portfolio.Totals(value: 210, cards: 6, unpriced: 3)) // euro, wherever the phone is
        #expect(PriceText.euro(totals.value, locale: Locale(identifier: "da_DK")) == "1.568,70\u{a0}kr.")
        #expect(PriceText.euro(totals.value, locale: Locale(identifier: "en_DK")) == "1.568,70\u{a0}kr.")
        #expect(PriceText.euro(totals.value, locale: Locale(identifier: "da_DE")) == "210,00\u{a0}€")
        #expect(PriceText.euro(totals.value, locale: Locale(identifier: "en_US")) == "€210.00")
    }

    @Test(arguments: [("eevee", 2), ("  ÉEVEE prism ", 2), ("074/131", 2), ("151", 3), ("charizard 151", 2), ("zzz", 0), ("", 16)])
    func search(text: String, count: Int) throws {
        #expect(try filled().list(.init(.newest), matching: text).count == count)
    }
}

struct PortfolioVersions {
    private let versions = ["normal", "reverse", "holo"]
    private func id(_ version: String) -> PortfolioEntry.ID { PortfolioEntry.ID(cardID: "en/sv01-001", version: version) }

    private func change(_ owned: Portfolio, _ from: String, _ to: String) {
        _ = owned.changeVersion(of: owned.entry(id(from))!, to: to)
    }

    @Test func thereAndBackAgain() {
        let owned = portfolio()
        owned.add(card(versions: versions), version: "normal")
        for _ in 0..<3 {
            change(owned, "normal", "reverse")
            #expect(owned.current(id("normal"))?.version == "reverse" && owned.current(id("reverse"))?.version == "reverse")
            change(owned, "reverse", "normal")
            #expect(owned.current(id("normal"))?.version == "normal" && owned.current(id("reverse"))?.version == "normal")
        }
        // Without an end this would never return.
        owned.remove(owned.entries[0])
        #expect(owned.current(id("normal")) == nil && owned.current(id("reverse")) == nil)
    }

    @Test func allTheWayRound() {
        let owned = portfolio()
        owned.add(card(versions: versions), version: "normal")
        var held: Set = ["normal"]
        for (from, to) in [("normal", "reverse"), ("reverse", "holo"), ("holo", "normal"), ("normal", "reverse")] {
            change(owned, from, to)
            held.insert(to)
            for version in held { #expect(owned.current(id(version))?.version == to) }
        }
        owned.remove(owned.entries[0])
        for version in versions { #expect(owned.current(id(version)) == nil) }
    }

    @Test func theSameVersionChangesNothing() {
        let owned = portfolio()
        owned.add(card(), version: "normal")
        var changes = 0
        owned.changed = { changes += 1 }
        #expect(owned.changeVersion(of: owned.entries[0], to: "normal") == owned.entries[0])
        #expect(changes == 0)
    }
}

struct PortfolioAndServer {
    @Test func unsentCountsWhatTheServerDoesNotHave() throws {
        let owned = portfolio(try SampleData.database())
        #expect(owned.unsent == 0)
        owned.add(card(), version: "normal")
        owned.add(card(), version: "normal")
        #expect(owned.unsent == 2)
        owned.remove(owned.entries.first { $0.card.id == "en/base1-4" }!)
        #expect(owned.unsent == 3)
    }

    @Test func unsentCannotBeToldWithoutADatabase() {
        #expect(Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged }.unsent == nil)
    }

    @Test func completeOnceThePortfolioHasCome() throws {
        #expect(!portfolio().complete)
        #expect(portfolio(try SampleData.empty()).complete)
    }

    @Test func aReloadShowsWhatCameFromElsewhere() async throws {
        let database = try PortfolioDatabase.inMemory()
        let owned = portfolio(database, catalog: try catalog(prices: ["en/sv01-001": [euro(3)]]))
        try database.add(SavedCard(card()), version: "normal", count: 2)
        #expect(owned.entries.isEmpty)
        await owned.reload()
        #expect(owned.owned("en/sv01-001") == ["normal": 2])
        #expect(owned.totals == Portfolio.Totals(value: 6, cards: 2, unpriced: 0))
    }

    /// Whenever the change lands while the reload is reading, what is shown is what is saved.
    @Test func changesMadeDuringAReloadStayOnTheScreen() async throws {
        let database = try PortfolioDatabase.inMemory(), owned = portfolio(database), scan = UUID()
        for round in 1...200 {
            let reloading = Task { await owned.reload() }
            for _ in 0..<(round % 4) { await Task.yield() }
            #expect(owned.add(card(), version: "normal", scan: scan))
            #expect(owned.owned(card().id) == ["normal": round])
            await reloading.value
            #expect(owned.owned(card().id) == ["normal": round])
            #expect(owned.added(from: scan) == ["normal": round])
        }
        #expect(try database.entries() == owned.entries)
    }

    @Test(arguments: [false, true])
    func undoAfterTheCopyWasRemovedElsewhere(reloaded: Bool) async throws {
        let database = try PortfolioDatabase.inMemory(), owned = portfolio(database), scan = UUID()
        owned.add(card(), version: "normal")
        owned.add(card(), version: "normal", scan: scan)
        try database.remove([owned.additions[0].copy])
        if reloaded {
            await owned.reload()
            #expect(owned.additions.isEmpty)
            #expect(!owned.undo(scan: scan, version: "normal"))
        } else {
            // Not heard of yet: there is nothing left to take away, and no other copy goes instead.
            owned.undo(scan: scan, version: "normal")
        }
        #expect(owned.additions.isEmpty)
        #expect(owned.owned(card().id) == ["normal": 1])
        #expect(try database.entries().map(\.quantity) == [1])
        #expect(!owned.saveFailed)
    }

    @Test func aVersionChangedElsewhereIsWhatIsUndone() async throws {
        let database = try PortfolioDatabase.inMemory(), owned = portfolio(database), scan = UUID()
        owned.add(card(), version: "normal", scan: scan)
        try database.change([owned.additions[0].copy], to: "reverse")
        await owned.reload()
        #expect(owned.added(from: scan) == ["reverse": 1])
        #expect(!owned.undo(scan: scan, version: "normal"))
        #expect(owned.undo(scan: scan, version: "reverse"))
        #expect(owned.entries.isEmpty)
    }
}

struct PortfolioNames {
    private func server(number: String, official: Int, versions: [String] = ["holo"]) throws -> Catalog {
        let catalog = Catalog.inMemory()
        let saved = SavedCard(id: "en/sv01-001", name: "Server Pineco", number: number, setID: "sv01", setName: "Server Set", versions: versions)
        try catalog.store(CatalogSet(id: "en/sv01", name: "Server Set", releaseDate: nil, official: official, cards: [saved]))
        return catalog
    }

    @Test func theServersNameNumberAndVersions() throws {
        let owned = portfolio(catalog: try server(number: "007/165", official: 165))
        let named = owned.named(card())
        #expect(named.id == card().id && named.name == "Server Pineco" && named.setName == "Server Set")
        #expect(named.number == "007" && named.official == 165 && named.displayNumber == "007/165")
        #expect(named.versions == ["holo"])
        #expect(named.refs == card().refs)
    }

    @Test func aNumberWithoutASetSize() throws {
        let named = portfolio(catalog: try server(number: "#044", official: 0)).named(card())
        #expect(named.number == "044" && named.official == 0 && named.displayNumber == "#044")
    }

    @Test func theScannersVersionsWhenTheServerHasNone() throws {
        let owned = portfolio(catalog: try server(number: "001/198", official: 198, versions: []))
        #expect(owned.named(card()).versions == ["normal", "reverse"])
    }

    @Test func aCardTheServerDoesNotHaveStaysAsItIs() {
        #expect(portfolio().named(card()) == card())
    }

    @Test func whatTheScannerFindsAndSavesHasTheServersNames() throws {
        let owned = portfolio(catalog: try server(number: "007/165", official: 165))
        let model = ScanModel(portfolio: owned, now: stepping())
        model.receive(ScanUpdate(event: .accept(card(), how: .number), present: true))
        #expect(model.recent.map(\.card.name) == ["Server Pineco"])
        #expect(model.recent.first?.version == "holo")
        model.add()
        #expect(owned.entries.first?.card.name == "Server Pineco" && owned.entries.first?.card.number == "007/165")
        model.receive(ScanUpdate(event: .choose([card()]), present: true))
        guard case .choose(let cards) = model.state else { return #expect(Bool(false), "not asking") }
        #expect(cards.map(\.name) == ["Server Pineco"])
    }
}

struct Prices {
    private let id = "en/sv01-001"

    @Test func unknownUntilAllPricesHaveCome() {
        let book = PriceBook(catalog: .inMemory())
        #expect(book[id] == nil)
        book.load([id])
        #expect(book[id] == nil)
    }

    @Test func noneWhenTheServerHasNone() throws {
        let book = PriceBook(catalog: try catalog(prices: [:]))
        #expect(book[id] == nil) // not asked for yet
        book.load([id])
        #expect(book[id] == CardPrices(cardID: id, prices: []))
    }

    @Test func aPriceThatHasComeIsKnownBeforeTheRest() throws {
        let catalog = Catalog.inMemory()
        try catalog.store(CardPrices(cardID: id, prices: [euro(2)]))
        let book = PriceBook(catalog: catalog)
        book.load([id, "en/sv01-002"])
        #expect(book[id]?.value(for: "normal") == 2)
        #expect(book["en/sv01-002"] == nil)
    }

    @Test func preparedInTheBackground() async throws {
        let book = PriceBook(catalog: try catalog(prices: [id: [euro(2)]]))
        await book.prepare([id, "en/sv01-002"])
        #expect(book[id]?.prices == [euro(2)])
        #expect(book["en/sv01-002"]?.prices == [])
    }

    @Test func aReloadShowsWhatIsNew() async throws {
        let catalog = Catalog.inMemory(), book = PriceBook(catalog: catalog)
        book.load([id, "en/sv01-002"])
        try catalog.store(CardPrices(cardID: id, prices: [euro(2)]))
        book.load([id])
        #expect(book[id] == nil) // read once
        await book.reload()
        #expect(book[id]?.value(for: "normal") == 2 && book["en/sv01-002"] == nil)
        try catalog.store(CardPrices(cardID: id, prices: [euro(3)]))
        try catalog.markComplete()
        await book.reload()
        #expect(book[id]?.value(for: "normal") == 3)
        #expect(book["en/sv01-002"]?.prices == [])
    }
}
