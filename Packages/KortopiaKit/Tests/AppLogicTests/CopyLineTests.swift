import CardScanner
import Foundation
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let versions = ["normal", "reverse", "holo"]
private let pineco = card(versions: versions)
private let saved = SavedCard(pineco)

/// Adds copies of the card in this version and condition.
private func add(_ database: PortfolioDatabase, _ version: String, _ condition: String = "", count: Int = 1, of card: SavedCard = saved) throws {
    try database.add(card, version: version, condition: condition, count: count)
}

private func text(_ lines: [CopyLine]) -> [String] { lines.map { "\($0.count) \($0.version) \($0.condition)" } }

struct CopyLines {
    @Test func copiesThatAreAlikeAreOneLine() throws {
        let database = try PortfolioDatabase.inMemory()
        try add(database, "normal", "near-mint", count: 30)
        try add(database, "normal", "played", count: 6)
        try add(database, "reverse", count: 4)
        let lines = portfolio(database).lines(of: saved.id)
        #expect(text(lines) == ["30 normal near-mint", "6 normal played", "4 reverse "])
        #expect(lines.allSatisfy { line in line.shown.map(\.id) == line.copies.map(\.id) && line.copies == line.copies.sorted { $0.isNewer(than: $1) } })
        #expect(portfolio(database).lines(of: "en/sv01-002").isEmpty)
    }

    @Test func theOpenedVersionFirstThenTheCardsAndTheBestConditionFirst() throws {
        let database = try PortfolioDatabase.inMemory()
        for (version, condition) in [("holo", ""), ("", ""), ("normal", ""), ("normal", "psa-10"), ("normal", "poor"), ("normal", "mint"), ("odd", ""), ("reverse", "")] {
            try add(database, version, condition)
        }
        let owned = portfolio(database)
        let normal = ["1 normal mint", "1 normal poor", "1 normal psa-10", "1 normal "]
        let order = owned.versions(of: saved)
        #expect(Array(order.prefix(3)) == versions && Set(order.dropFirst(3)) == ["", "odd"] && order.count == 5)
        #expect(text(owned.lines(of: saved.id)) == normal + ["1 reverse ", "1 holo "] + order.dropFirst(3).map { "1 \($0) " })
        #expect(Array(text(owned.lines(of: saved.id, first: "holo")).prefix(5)) == ["1 holo "] + normal)
        // A version that we don't have any more changes nothing.
        #expect(owned.lines(of: saved.id, first: "gone") == owned.lines(of: saved.id))
    }

    @Test func theCardListsVersionsComeFirstAndUnknownOnlyWhenWeHaveIt() throws {
        let catalog = Catalog.inMemory()
        try catalog.store(CatalogSet(id: "en/sv01", name: "Scarlet & Violet", releaseDate: nil, official: 0,
                                     cards: [SavedCard(card(versions: ["holo", "normal"]))]))
        let owned = portfolio(catalog: catalog)
        #expect(owned.versions(of: saved) == ["holo", "normal", "reverse"])
    }

    @Test func theSameCardInAnotherLanguageIsAnotherCard() throws {
        let database = try PortfolioDatabase.inMemory(), japanese = SavedCard(card(versions: versions, language: "ja"))
        try add(database, "normal")
        try add(database, "reverse", count: 2, of: japanese)
        let owned = portfolio(database)
        #expect(text(owned.lines(of: saved.id)) == ["1 normal "] && text(owned.lines(of: japanese.id)) == ["2 reverse "])
        #expect(owned.several.isEmpty)
    }

    @Test func aLineStaysTheSameOneWhileCopiesComeAndGo() throws {
        let database = try PortfolioDatabase.inMemory()
        for _ in 0..<3 { try add(database, "normal") }
        let owned = portfolio(database)
        var line = owned.lines(of: saved.id)[0]
        let id = line.id
        func now() throws -> CopyLine { try #require(owned.lines(of: saved.id).first { $0.version == "reverse" || $0.version == "normal" }) }
        #expect(owned.addOne(like: line, saved))
        line = try now()
        #expect(line.count == 4 && line.id == id)
        #expect(owned.change(line, .one, .remove) == .done)
        line = try now()
        #expect(line.count == 3 && line.id == id)
        #expect(owned.change(line, .all, .version("reverse")) == .done)
        #expect(try now().id == id)
    }

    @Test func severalAreTheCardsOfMoreThanOneVersion() throws {
        let owned = portfolio()
        owned.add(pineco, version: "normal")
        #expect(owned.several.isEmpty)
        owned.add(pineco, version: "reverse")
        #expect(owned.several == [saved.id])
        #expect(portfolio(owned.database).several == [saved.id])
        #expect(owned.change(owned.lines(of: saved.id, first: "reverse").prefix(1).map { $0 }, .remove) == .done)
        #expect(owned.several.isEmpty)
    }

    @Test func howManyOfEachVersionInTheCardsOrder() throws {
        let database = try PortfolioDatabase.inMemory()
        try add(database, "reverse")
        try add(database, "normal", count: 4)
        #expect(CopyText.versions(portfolio(database).entries) == "4 Normal, 1 Reverse")
    }

    @Test func whatALineSaysWhenItIsNotGraded() throws {
        let database = try PortfolioDatabase.inMemory()
        try add(database, "normal", "near-mint")
        try add(database, "reverse")
        // The best condition first, not set last; in the tests the localized key is its own text.
        #expect(portfolio(database).lines(of: saved.id).map(\.conditionText) == ["Near Mint", "Condition not set"])
    }
}

struct CopyLineWorth {
    private let usual = ["mint": 100, "near-mint": 100, "good": 75, "played": 40]

    private func filled() throws -> Portfolio {
        let database = try PortfolioDatabase.inMemory()
        try database.db.write { _ = try PortfolioDatabase.save($0, ConditionShares(usual)) }
        try add(database, "normal", "near-mint", count: 3)
        try add(database, "normal", "good", count: 2)
        try add(database, "reverse", "played")
        try add(database, "holo", count: 4)
        let owned = portfolio(database, catalog: try catalog(prices: [saved.id: [euro(0.10), euro(8.47, "reverse")]]))
        owned.prices.load([saved.id])
        return owned
    }

    @Test func eachLineByItsOwnVersionsPrice() throws {
        let owned = try filled(), lines = owned.lines(of: saved.id)
        #expect(lines.map { owned.part($0)?.cents } == [30, 16, 339, nil])
        #expect(lines.map { owned.part($0)?.share } == [nil, 75, 40, nil])
    }

    @Test func theTotalIsWhatTheEntriesAreWorthInWholeCents() throws {
        let owned = try filled(), total = owned.total(of: owned.lines(of: saved.id))
        #expect(total == Portfolio.CopiesTotal(worth: .init(cents: 385, calculated: true), unpriced: 4))
        #expect(total.worth?.cents == owned.entries.compactMap(owned.worth(of:)).reduce(0) { $0 + $1.cents })
        #expect(owned.totals == Portfolio.Totals(value: 3.85, cards: 10, unpriced: total.unpriced))
    }

    @Test func noWorthWhenNoLineHasAPrice() {
        let owned = portfolio()
        owned.add(pineco, version: "normal")
        #expect(owned.total(of: owned.lines(of: saved.id)) == Portfolio.CopiesTotal(worth: nil, unpriced: 1))
    }
}
