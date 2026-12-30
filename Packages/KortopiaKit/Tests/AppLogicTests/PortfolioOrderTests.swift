import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

struct PortfolioOrderSaving {
    @Test(arguments: Portfolio.Sort.allCases)
    func savedAsBefore(sort: Portfolio.Sort) {
        #expect(Portfolio.Order(rawValue: sort.rawValue) == Portfolio.Order(sort))
        let turned = Portfolio.Order(sort, reversed: true)
        #expect(turned.rawValue == "\(sort.rawValue)-reversed")
        #expect(Portfolio.Order(rawValue: turned.rawValue) == turned)
    }

    @Test(arguments: ["", "price", "-reversed", "value-", "value-reversed-reversed", "Value"])
    func junk(text: String) {
        #expect(Portfolio.Order(rawValue: text) == nil)
    }

    @Test func anotherSortStartsInItsOwnOrder() {
        var order = Portfolio.Order(.value, reversed: true)
        order.sort = .value
        #expect(order.reversed)
        order.sort = .name
        #expect(!order.reversed)
    }
}

struct PortfolioOrdering {
    /// Cards with these numbers, the first one added first.
    private func owning(numbers: [String]) throws -> Portfolio {
        let database = try PortfolioDatabase.inMemory()
        for (index, number) in numbers.enumerated() {
            let saved = SavedCard(id: "en/x-\(index)", name: "Pineco", number: number, setID: "x", setName: "X", versions: [])
            try database.add(saved, version: "", at: Date(timeIntervalSince1970: Double(index)))
        }
        return portfolio(database)
    }

    @Test(arguments: Portfolio.Sort.allCases)
    func bothDirections(sort: Portfolio.Sort) throws {
        let owned = portfolio(try SampleData.database(), catalog: try SampleData.catalog())
        owned.prices.load(owned.entries.map(\.card.id))
        let start = owned.list(.init(sort)), turned = owned.list(.init(sort, reversed: true))
        #expect(start.count == 16 && Set(start) == Set(turned))
        switch sort {
        case .newest: #expect(start == owned.entries && turned == owned.entries.reversed())
        case .name: #expect(start.first?.card.name == "Bulbasaur" && turned.first?.card.name == "Venusaur ex")
        case .value: #expect(start.first?.card.name == "Umbreon ex" && turned.first?.card.name == "Spinarak")
        case .set: #expect(start.first?.card.setName == "151" && turned.first?.card.setName == "White Flare")
        }
    }

    @Test(arguments: [Portfolio.Sort.name, .value, .set], [false, true])
    func equalCardsStayNewestFirst(sort: Portfolio.Sort, reversed: Bool) throws {
        let owned = try owning(numbers: Array(repeating: "1", count: 40))
        let order = Portfolio.Order(sort, reversed: reversed), newest = owned.entries
        #expect(owned.list(order) == newest)
        #expect(owned.list(order) == newest)
        owned.setQuantity(3, of: owned.entries[20])
        #expect(owned.list(order).map(\.id) == newest.map(\.id))
    }

    @Test func numbers() throws {
        let sorted = ["#?", "001/198", "2", "#010", "044", "60/122", "60a/122", "61/122", "99999999999999999999999",
                      "", "#A", "#FOUR", "SH2", "SH10", "TG1/TG30", "#XY150a"]
        let expected = ["001/198", "2", "#010", "044", "60/122", "60a/122", "61/122", "99999999999999999999999",
                        "", "#?", "#A", "#FOUR", "SH2", "SH10", "TG1/TG30", "#XY150a"]
        let owned = try owning(numbers: sorted.shuffled())
        #expect(owned.list(.init(.set)).map(\.card.number) == expected)
        #expect(owned.list(.init(.set, reversed: true)).map(\.card.number) == expected)
    }

    @Test func withoutAPriceComesLast() throws {
        let owned = portfolio(catalog: try catalog(prices: ["en/sv01-001": [euro(1)], "en/sv01-002": [euro(5)]]))
        for number in 1...6 { _ = owned.add(card("sv01-00\(number)"), version: "normal") }
        func numbers(_ reversed: Bool) -> [String] {
            owned.list(.init(.value, reversed: reversed)).map { String($0.card.number.prefix(3)) }
        }
        #expect(numbers(false) == ["002", "001", "006", "005", "004", "003"])
        #expect(numbers(true) == ["001", "002", "006", "005", "004", "003"])
    }
}

struct PortfolioSets {
    private func filled() -> Portfolio {
        let owned = portfolio()
        for (ref, set, version, language) in [("sv01-010", "Scarlet", "normal", "en"), ("sv01-002", "Scarlet", "normal", "en"),
                                              ("sv01-002", "Scarlet", "normal", "en"), ("sv01-002", "Scarlet", "reverse", "en"),
                                              ("sv01-001", "Ancient", "normal", "da"), ("sv02-001", "Paldea", "normal", "en"),
                                              // Saved later under a new name.
                                              ("sv01-030", "Scarlet & Violet", "normal", "en")] {
            _ = owned.add(card(ref, set: set, language: language), version: version)
        }
        return owned
    }

    @Test func oneGroupForEachSetAndLanguage() {
        let owned = filled(), groups = owned.groups(.init(.set))
        #expect(groups.map(\.id) == ["da/sv01", "en/sv02", "en/sv01"])
        #expect(groups.map(\.setName) == ["Ancient", "Paldea", "Scarlet & Violet"])
        #expect(groups.map(\.total) == [1, 1, 5])
        #expect(groups.map(\.shown) == [1, 1, 5])
        #expect(groups.map(\.total).reduce(0, +) == owned.totals.cards)
        #expect(groups[2].entries.map { $0.card.number.prefix(3) } == ["002", "002", "010", "030"])
        let turned = owned.groups(.init(.set, reversed: true))
        #expect(turned == groups.reversed())
    }

    @Test func searchShowsOnlySetsWithAMatch() {
        let groups = filled().groups(.init(.set), matching: "010")
        #expect(groups.map(\.setName) == ["Scarlet & Violet"])
        #expect(groups.map(\.shown) == [1] && groups.map(\.total) == [5])
    }

    @Test(arguments: Portfolio.Sort.allCases)
    func noMatchNoGroups(sort: Portfolio.Sort) {
        #expect(filled().groups(.init(sort), matching: "zzz").isEmpty)
    }

    @Test func noHeadersWhenNotSortedBySet() {
        let groups = filled().groups(.init(.name))
        #expect(groups.map(\.id) == [""] && groups[0].setName == nil)
    }
}

struct PortfolioOtherLanguages {
    /// The same set id and number in two languages, with names that are the same too.
    private func filled() -> Portfolio {
        let owned = portfolio()
        _ = owned.add(card("SV2a-025", name: "ピカチュウ", set: "151", language: "ja"), version: "normal")
        _ = owned.add(card("SV2a-025", name: "Pikachu", set: "151"), version: "normal")
        return owned
    }

    private func found(_ search: String) -> [String] { filled().list(.init(.name), matching: search).map(\.card.language).sorted() }

    @Test func aGroupForEachWithItsLanguageAndCode() {
        let groups = filled().groups(.init(.set))
        #expect(groups.map(\.id) == ["en/SV2a", "ja/SV2a"])
        #expect(groups.map(\.setName) == ["151", "151"])
        #expect(groups.map(\.setLabel) == [nil, "Japanese · SV2a"])
        #expect(filled().groups(.init(.name))[0].setLabel == nil)
    }

    @Test(arguments: ["Japanese", "japan", "SV2a", "ｓｖ２ａ", "ﾋﾟｶﾁｭｳ", "japanese 025", "ピカチュウ"])
    func foundByLanguageCodeAndAnyWidth(search: String) {
        #expect(found(search) == ["ja"])
    }

    @Test func englishIsFoundAsBefore() {
        #expect(found("English").isEmpty)
        #expect(found("pikachu") == ["en"])
        #expect(found("ＰＩＫＡ") == ["en"])
        // Only from the start of a word, so that a few letters don't find a language.
        #expect(found("anese").isEmpty)
        #expect(found("151") == ["en", "ja"])
    }
}
