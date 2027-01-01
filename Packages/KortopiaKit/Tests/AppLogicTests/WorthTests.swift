import CardScanner
import Foundation
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let usual = ["mint": 100, "near-mint": 100, "excellent": 90, "good": 75, "light-played": 55, "played": 40, "poor": 30]

/// A portfolio that has the server's shares, and these prices for the normal version of cards 001, 002...
private func priced(_ prices: [VersionPrice], shares: [String: Int] = usual, database: PortfolioDatabase? = nil) throws -> Portfolio {
    let database = try database ?? PortfolioDatabase.inMemory()
    try write(shares, in: database)
    let ids = prices.indices.map { ("en/sv01-00\($0 + 1)", [prices[$0]]) }
    return portfolio(database, catalog: try catalog(prices: Dictionary(uniqueKeysWithValues: ids)))
}

/// As a sync would.
private func write(_ shares: [String: Int], in database: PortfolioDatabase) throws {
    try database.db.write { _ = try PortfolioDatabase.save($0, ConditionShares(shares)) }
}

/// Adds one copy of card `number` in each of these conditions, the first one newest.
@discardableResult
private func add(_ owned: Portfolio, _ number: Int = 1, _ conditions: String...) -> PortfolioEntry {
    let ref = "sv01-00\(number)"
    for condition in conditions.reversed() {
        owned.add(card(ref), version: "normal")
        let entry = owned.entry(.init(cardID: "en/\(ref)", version: "normal"))!
        owned.setCondition(condition, of: [entry.copies[0]], in: entry)
    }
    let entry = owned.entry(.init(cardID: "en/\(ref)", version: "normal"))!
    owned.prices.load([entry.card.id])
    return entry
}

private func worth(_ cents: Int, _ calculated: Bool) -> Portfolio.Worth { Portfolio.Worth(cents: Double(cents), calculated: calculated) }

struct WorthOfCopies {
    @Test func eachCopyInItsOwnCondition() throws {
        let owned = try priced([euro(12.50, low: 4)])
        let entry = add(owned, 1, "good", "good", "poor", "near-mint", "")
        #expect(owned.worth(of: entry) == worth(938 + 938 + 375 + 1250 + 1250, true))
        #expect(owned.value(of: entry) == 47.51)
        #expect(owned.totals == Portfolio.Totals(value: 47.51, cards: 5, unpriced: 0))
    }

    @Test func thePriceAsItIsIsNotCalculated() throws {
        let owned = try priced([euro(12.50), euro(nil, low: 4), euro(0.01), euro(3)])
        #expect(owned.worth(of: add(owned, 1, "", "mint", "near-mint")) == worth(3750, false))
        #expect(owned.worth(of: add(owned, 2, "poor")) == worth(400, false))
        #expect(owned.worth(of: add(owned, 3, "poor", "good")) == worth(2, false))
        #expect(owned.worth(of: add(owned, 4, "psa-10")) == worth(300, false))
        for entry in owned.entries { #expect(owned.lines(of: entry.card.id).allSatisfy { owned.part($0)?.share == nil }) }
    }

    @Test func noneWithoutAPrice() throws {
        let owned = try priced([euro(nil)])
        let entry = add(owned, 1, "good")
        #expect(owned.worth(of: entry) == nil && owned.value(of: entry) == nil)
        #expect(owned.part(owned.lines(of: entry.card.id)[0]) == nil)
        #expect(owned.totals == Portfolio.Totals(value: 0, cards: 1, unpriced: 1))
    }

    @Test func theTotalAddsWholeCents() throws {
        let owned = try priced([euro(0.10), euro(0.20)])
        add(owned, 1, "")
        add(owned, 2, "")
        #expect(owned.totals.value == 0.30) // not 0.30000000000000004
    }

    @Test func aWornCardSortsBelowACheaperOneInGoodCondition() throws {
        let owned = try priced([euro(10), euro(8)])
        add(owned, 1, "")
        add(owned, 2, "")
        #expect(owned.list(.init(.value)).map(\.card.id) == ["en/sv01-001", "en/sv01-002"])
        let dear = owned.entry(.init(cardID: "en/sv01-001", version: "normal"))!
        owned.setCondition("good", of: dear.copies, in: dear)
        #expect(owned.list(.init(.value)).map(\.card.id) == ["en/sv01-002", "en/sv01-001"])
    }

    @Test func aChangeOfConditionGivesTheNewValueAtOnce() throws {
        let owned = try priced([euro(10)])
        let entry = add(owned, 1, "")
        #expect(owned.totals.value == 10)
        owned.setCondition("poor", of: entry.copies, in: entry)
        #expect(owned.worth(of: owned.entries[0]) == worth(300, true) && owned.totals.value == 3)
        owned.setCondition("", of: entry.copies, in: entry)
        #expect(owned.worth(of: owned.entries[0]) == worth(1000, false) && owned.totals.value == 10)
    }

    @Test func otherSharesComeWithAReload() async throws {
        let database = try PortfolioDatabase.inMemory(), owned = try priced([euro(10)], shares: [:], database: database)
        add(owned, 1, "good")
        #expect(owned.shares == ConditionShares() && owned.totals.value == 10)
        let entries = owned.entries
        try write(usual, in: database)
        await owned.reload()
        #expect(owned.entries == entries && owned.shares == ConditionShares(usual) && owned.totals.value == 7.5)
        try write([:], in: database)
        await owned.reload()
        #expect(owned.shares == ConditionShares() && owned.totals.value == 10)
    }

    @Test func theSampleHasShares() throws {
        #expect(portfolio(try SampleData.database()).shares == ConditionShares(usual))
        #expect(portfolio(try SampleData.empty()).shares == ConditionShares())
    }
}

struct WorthParts {
    @Test func oneForEachLineBestFirst() throws {
        let owned = try priced([euro(8.47)])
        let entry = add(owned, 1, "", "light-played", "near-mint", "light-played", "psa-10")
        let lines = owned.lines(of: entry.card.id), parts = lines.compactMap(owned.part)
        #expect(lines.map(\.condition) == ["near-mint", "light-played", "psa-10", ""])
        #expect(parts == [
            .init(count: 1, copy: CopyPrice(price: 847, cents: 847, basis: .usual)),
            .init(count: 2, copy: CopyPrice(price: 847, cents: 466, basis: .condition(55))),
            .init(count: 1, copy: CopyPrice(price: 847, cents: 847, basis: .usual)),
            .init(count: 1, copy: CopyPrice(price: 847, cents: 847, basis: .usual)),
        ])
        #expect(parts.map(\.cents) == [847, 932, 847, 847])
        #expect(parts.reduce(0) { $0 + $1.cents } == owned.worth(of: entry)?.cents)
    }
}

struct SetWorth {
    private func set(_ owned: Portfolio) throws -> SetModel {
        let catalog = Catalog.inMemory()
        try catalog.store(CatalogSet(id: "en/sv01", name: "Scarlet & Violet", releaseDate: "2023-03-31", official: 0,
                                     cards: (1...3).map { SavedCard(card("sv01-00\($0)")) }))
        try catalog.markComplete()
        return SetModel(id: "en/sv01", name: "Scarlet & Violet", portfolio: owned, list: CardList(catalog: catalog))
    }

    @Test func ourCardsFollowTheirConditionAndMissingOnesDoNot() throws {
        let owned = try priced([euro(10), euro(8), euro(9)])
        add(owned, 1, "good")
        add(owned, 2, "")
        owned.add(card("sv01-001"), version: "reverse")
        let model = try set(owned)
        let items = model.items(.all, .init(.number))
        // The reverse version has no price.
        #expect(items.map(model.worth) == [worth(750, true), worth(800, false), worth(900, false)])
        #expect(model.totals == Portfolio.Totals(value: 15.5, cards: 3, unpriced: 1))
        #expect(model.items(.all, .init(.value)).map(\.id) == ["en/sv01-003", "en/sv01-002", "en/sv01-001"])
    }
}

struct WorthTexts {
    let english = inEuro("en_US"), danish = inKroner("da_DK")

    @Test func aCalculatedPriceIsMarked() {
        #expect(english.worth(worth(466, true)) == "≈\u{a0}€4.66")
        #expect(danish.worth(worth(466, true)) == "≈\u{a0}34,81\u{a0}kr.")
        #expect(english.worth(worth(466, false)) == "€4.66")
        #expect(danish.worth(worth(466, false)) == "34,81\u{a0}kr.")
    }

    /// The package has no string catalog, so the words are English here whatever the locale.
    @Test func voiceOverSaysAbout() {
        #expect(english.spoken(worth(466, true)) == "about €4.66")
        #expect(danish.spoken(worth(466, true)) == "about 34,81\u{a0}kr.")
        #expect(english.spoken(worth(466, false)) == "€4.66")
        #expect(danish.spoken(worth(466, false)) == "34,81\u{a0}kr.")
    }

    @Test func whatAPartIsMadeOf() {
        func text(_ count: Int, _ share: Int?, _ prices: PriceText) -> String? {
            prices.explanation(.init(count: count, copy: CopyPrice(price: 847, cents: share == nil ? 847 : 466, basis: share.map { .condition($0) } ?? .usual)))
        }
        let percent = 0.55.formatted(.percent.locale(danish.locale))
        #expect(text(1, 55, english) == "55% of €8.47")
        #expect(text(2, 55, english) == "55% of €8.47 each")
        #expect(text(2, nil, english) == "€8.47 each")
        #expect(text(1, nil, english) == nil)
        #expect(text(1, 55, danish) == "\(percent) of 63,27\u{a0}kr.")
        #expect(text(2, nil, danish) == "63,27\u{a0}kr. each")
    }
}
