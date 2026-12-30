import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private func listed(_ cards: [Card], set: String = "sv01", language: String = "en", official: Int = 0,
                    released: String = "2023-03-31") -> CatalogSet {
    CatalogSet(id: "\(language)/\(set)", name: "Scarlet & Violet", releaseDate: released, official: official, cards: cards.map(SavedCard.init))
}

/// A card list that has all come.
private func cardList(_ sets: CatalogSet..., in catalog: Catalog = .inMemory()) -> CardList {
    for set in sets { try! catalog.store(set) }
    try! catalog.markComplete()
    return CardList(catalog: catalog)
}

/// Cards 001 to 004, of which 003 is named to come first by name.
private let cards = [card("sv01-001", name: "Pineco"), card("sv01-002", name: "Spinarak"),
                     card("sv01-003", name: "Abra"), card("sv01-004", name: "Pineco")]

private func model(_ owned: Portfolio, _ list: CardList, id: String = "en/sv01") -> SetModel {
    SetModel(id: id, name: "Scarlet & Violet", portfolio: owned, list: list)
}

private func numbers(_ items: [SetModel.Item]) -> [Int] { items.map { Int($0.card.number.drop { $0 == "#" }.prefix(3))! } }

private func priced(_ prices: [String: [VersionPrice]]) throws -> Portfolio { portfolio(catalog: try catalog(prices: prices)) }

struct SetCards {
    @Test func oneCardWhateverTheVersionsAndCopies() {
        let owned = portfolio()
        for version in ["normal", "normal", "reverse"] { owned.add(cards[1], version: version) }
        let set = model(owned, cardList(listed(cards)))
        #expect(set.ownedCount == 1 && set.total == 4 && set.totals.cards == 3)
        let mine = set.items(.owned, .init(.number))
        #expect(numbers(mine) == [2] && mine[0].quantity == 3 && mine[0].entries.map(\.version) == ["reverse", "normal"])
        let all = set.items(.all, .init(.number))
        #expect(numbers(all) == [1, 2, 3, 4])
        #expect(all.map(\.owned) == [false, true, false, false])
    }

    @Test func aMissingCardIsWorthOneOfItsMostCommonVersion() throws {
        let owned = try priced(["en/sv01-001": [euro(9, "reverse")]])
        owned.add(card("sv01-002"), version: "normal")
        let set = model(owned, cardList(listed(cards)))
        let missing = set.items(.all, .init(.number))[0]
        #expect(set.isPriceKnown(missing))
        #expect(set.worth(missing) == nil) // never the reverse version's price
    }

    @Test func ourCardsAreWorthAllCopiesOfAllVersions() throws {
        let owned = try priced(["en/sv01-001": [euro(2)], "en/sv01-002": [euro(nil, low: 4)]])
        for number in [1, 1, 2, 2, 3] { owned.add(cards[number - 1], version: "normal") }
        owned.add(cards[0], version: "reverse")
        let mine = model(owned, cardList(listed(cards)))
        #expect(mine.items(.owned, .init(.number)).map { mine.worth($0)?.euro } == [4, 8, nil])
    }

    @Test func sortedBothWaysWithUnknownPricesLast() throws {
        let owned = try priced(["en/sv01-001": [euro(1)], "en/sv01-002": [euro(5)]])
        let set = model(owned, cardList(listed(cards)))
        func order(_ sort: SetModel.Sort, _ reversed: Bool) -> [Int] { numbers(set.items(.all, .init(sort, reversed: reversed))) }
        #expect(order(.number, false) == [1, 2, 3, 4] && order(.number, true) == [4, 3, 2, 1])
        // Cards with the same name stay by number.
        #expect(order(.name, false) == [3, 1, 4, 2] && order(.name, true) == [2, 1, 4, 3])
        #expect(order(.value, false) == [2, 1, 3, 4] && order(.value, true) == [1, 2, 3, 4])
    }

    @Test func cardsDontMoveWhilePricesComeIn() async throws {
        let catalog = Catalog.inMemory(), owned = portfolio(catalog: catalog)
        owned.add(cards[0], version: "normal")
        let set = model(owned, cardList(listed(cards), in: catalog))
        let byValue = SetModel.Order(.value)
        #expect(numbers(set.items(.all, byValue)) == [1, 2, 3, 4])
        try catalog.store(CardPrices(cardID: "en/sv01-004", prices: [euro(1)]))
        await owned.prices.reload()
        #expect(numbers(set.items(.all, byValue)) == [1, 2, 3, 4])
        #expect(set.worth(set.items(.all, byValue)[3])?.euro == 1) // shown at once
        owned.setQuantity(5, of: owned.entries[0])
        #expect(numbers(set.items(.all, byValue)) == [1, 2, 3, 4])
        set.settle()
        #expect(numbers(set.items(.all, byValue)) == [4, 1, 2, 3])
    }

    @Test func changesAreSeenAtOnceAlsoTheLastCard() {
        let owned = portfolio()
        owned.add(cards[1], version: "normal")
        let set = model(owned, cardList(listed(cards)))
        owned.setQuantity(3, of: owned.entries[0])
        #expect(set.items(.owned, .init(.number))[0].quantity == 3 && set.totals.cards == 3)
        owned.remove(owned.entries[0])
        #expect(set.items(.owned, .init(.number)).isEmpty && set.items(.all, .init(.number)).count == 4)
        #expect(set.ownedCount == 0 && set.totals == Portfolio.Totals())
    }

    @Test func aSetThatIsNotInTheListStillShowsOurCards() {
        let owned = portfolio()
        owned.add(cards[1], version: "normal")
        let set = model(owned, cardList())
        #expect(!set.listed && !set.loading && set.total == nil && set.released == nil)
        #expect(numbers(set.items(.all, .init(.number))) == [2])
    }

    @Test func aCardThatIsNotInTheListIsShownAndCounted() {
        let owned = portfolio()
        for ref in ["sv01-009", "sv01-001"] { owned.add(card(ref), version: "normal") }
        let set = model(owned, cardList(listed(Array(cards.prefix(1)))))
        #expect(numbers(set.items(.all, .init(.number))) == [1, 9])
        #expect(set.ownedCount == 2 && set.total == 2)
    }

    @Test func thePrintedSizeCountsWhenItIsLarger() {
        #expect(model(portfolio(), cardList(listed(cards, official: 198))).total == 198)
    }

    @Test func theListMayArriveLater() throws {
        let catalog = Catalog.inMemory(), list = CardList(catalog: catalog), owned = portfolio()
        owned.add(cards[1], version: "normal")
        let set = model(owned, list)
        #expect(set.loading && !set.listed && set.items(.all, .init(.number)).count == 1)
        try catalog.store(listed(cards))
        try catalog.markComplete()
        list.changed()
        #expect(!set.loading && set.listed && set.items(.all, .init(.number)).count == 4)
        // And it may grow with a later sync.
        try catalog.store(listed([card("sv01-005")]))
        #expect(set.total == 4)
        list.changed()
        #expect(set.total == 5)
    }

    @Test func twoLanguagesWithTheSameSetAreKeptApart() {
        let owned = portfolio(), japanese = card("sv01-001", language: "ja")
        owned.add(japanese, version: "normal")
        let list = cardList(listed(cards), listed([japanese], language: "ja"))
        #expect(model(owned, list).ownedCount == 0)
        let other = model(owned, list, id: "ja/sv01")
        #expect(other.ownedCount == 1 && other.total == 1)
    }

    @Test func releasedOnADayInUTC() {
        #expect(model(portfolio(), cardList(listed(cards))).released == Date(timeIntervalSince1970: 1_680_220_800))
        #expect(model(portfolio(), cardList(listed(cards, released: "soon"))).released == nil)
    }

    @Test(arguments: SetModel.Sort.allCases)
    func orderIsSaved(sort: SetModel.Sort) {
        let turned = SetModel.Order(sort, reversed: true)
        #expect(turned.rawValue == "\(sort.rawValue)-reversed" && SetModel.Order(rawValue: turned.rawValue) == turned)
        #expect(SetModel.Order(rawValue: sort.rawValue) == SetModel.Order(sort))
    }
}
