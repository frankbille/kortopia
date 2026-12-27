import CardScanner
import Foundation
import GRDB
import KortopiaKit
import Testing
@testable import AppLogic

struct PortfolioChanges {
    @Test func addingIsSavedAndCounted() throws {
        let database = try PortfolioDatabase.inMemory(), owned = portfolio(database)
        let first = owned.add(card(), version: "normal")
        owned.add(card(), version: "normal")
        owned.add(card(), version: "reverse")
        #expect(first == Portfolio.Addition(cardID: "en/sv01-001", version: "normal"))
        #expect(owned.owned("en/sv01-001") == ["normal": 2, "reverse": 1])
        #expect(try database.entries().map(\.quantity).sorted() == [1, 2])
        #expect(owned.entries.first?.card.number == "001/198")
        #expect(portfolio(database).entries == owned.entries)
    }

    @Test func undoTakesAwayOneCopy() {
        let owned = portfolio()
        let addition = owned.add(card(), version: "normal")!
        owned.add(card(), version: "normal")
        #expect(owned.undoAdd(addition))
        #expect(owned.owned(addition.cardID) == ["normal": 1])
        #expect(owned.undoAdd(addition))
        #expect(owned.entries.isEmpty)
        #expect(!owned.undoAdd(addition))
    }

    @Test func quantityVersionAndRemove() {
        let owned = portfolio()
        owned.add(card(), version: "normal")
        owned.add(card(), version: "reverse")
        let normal = owned.entries.first { $0.version == "normal" }!
        #expect(owned.setQuantity(3, of: normal))
        let merged = owned.changeVersion(of: normal, to: "reverse")
        #expect(merged?.quantity == 4)
        #expect(owned.entries.count == 1)
        #expect(owned.remove(owned.entries[0]))
        #expect(owned.entries.isEmpty)
    }

    @Test(arguments: [PortfolioError.newerVersion, .damaged, .entryNotFound])
    func withoutADatabaseNothingLooksSaved(error: PortfolioError) {
        let owned = Portfolio(source: NoPrices()) { throw error }
        #expect(owned.problem == (error == .newerVersion ? .newerVersion : error == .damaged ? .damaged : .unreadable))
        #expect(!owned.available)
        #expect(owned.add(card(), version: "normal") == nil)
        #expect(owned.saveFailed)
        #expect(owned.entries.isEmpty)
    }

    @Test func aFailedWriteIsReported() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "AppLogicTests-\(UUID().uuidString)/p.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let database = try PortfolioDatabase(url: url)
        // A rule added from outside makes every insert fail.
        try DatabaseQueue(path: url.path).write { try $0.execute(sql: "CREATE TRIGGER no BEFORE INSERT ON entry BEGIN SELECT RAISE(ABORT, 'no'); END") }
        let owned = portfolio(database)
        #expect(owned.add(card(), version: "normal") == nil)
        #expect(owned.saveFailed)
        #expect(owned.entries.isEmpty)
    }
}

struct PortfolioReading {
    func filled() throws -> Portfolio {
        let owned = portfolio(try SampleData.database())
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

    @Test func theTotalIsInKronerOnlyInDenmarkAndWithoutDollars() async {
        let owned = Portfolio(source: FixedPrices(prices: [
            "en/sv01-001": VersionPrice(version: "normal", eur: 100, usd: 90),
            "en/sv01-002": VersionPrice(version: "reverse", eurLow: 10),
            "en/sv01-003": VersionPrice(version: "normal", usd: 50),
        ])) { try .inMemory() }
        for (ref, version, copies) in [("sv01-001", "normal", 2), ("sv01-002", "reverse", 1), ("sv01-003", "normal", 3)] {
            for _ in 0..<copies { _ = owned.add(card(ref), version: version) }
        }
        await owned.refreshPrices()
        let totals = owned.totals
        #expect(totals == Portfolio.Totals(value: 210, cards: 6, unpriced: 3)) // euro, wherever the phone is
        #expect(PriceText.euro(totals.value, locale: Locale(identifier: "da_DK")) == "1.568,70\u{a0}kr.")
        #expect(PriceText.euro(totals.value, locale: Locale(identifier: "en_DK")) == "1.568,70\u{a0}kr.")
        #expect(PriceText.euro(totals.value, locale: Locale(identifier: "da_DE")) == "210,00\u{a0}€")
        #expect(PriceText.euro(totals.value, locale: Locale(identifier: "en_US")) == "€210.00")
    }

    @Test func sorting() throws {
        let owned = try filled()
        #expect(owned.list(sortedBy: .newest) == owned.entries)
        #expect(owned.list(sortedBy: .name).first?.card.name == "Bulbasaur")
        #expect(owned.list(sortedBy: .value).first?.card.name == "Umbreon ex")
        #expect(owned.list(sortedBy: .set).first?.card.setName == "151")
        #expect(owned.list(sortedBy: .set).prefix(3).map(\.card.number) == ["006/165", "025/165", "199/165"])
    }

    @Test(arguments: [("eevee", 2), ("  ÉEVEE prism ", 2), ("074/131", 2), ("151", 3), ("charizard 151", 2), ("zzz", 0), ("", 16)])
    func search(text: String, count: Int) throws {
        #expect(try filled().list(sortedBy: .newest, matching: text).count == count)
    }
}
