import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private typealias Versions = [String]

private func saved(_ number: Int, _ versions: [String], set: String) -> SavedCard {
    let parts = set.split(separator: "/").map(String.init), text = String(format: "%03d", number)
    return SavedCard(id: "\(set)-\(text)", name: "Pebblit", number: text, setID: parts[1], setName: "Moss Hollow", versions: versions)
}

/// The cards given, numbered from 1, then as many more as say what the set is like: normal with a reverse, and one that is holo.
private func catalogSet(_ cards: [[String]], id: String = "en/moss1", more: Int = 30, filler: [String] = ["normal", "reverse"], holo: Bool = true,
                        official: Int = 0) -> CatalogSet {
    let all = cards + Array(repeating: filler, count: more) + (holo ? [["holo"]] : [])
    return CatalogSet(id: id, name: "Moss Hollow", releaseDate: "2025-03-14", official: official,
                      cards: all.enumerated().map { saved($0.offset + 1, $0.element, set: id) })
}

/// How many versions the cards count for, without those that were added to fill the set.
private func count(_ cards: [[String]], id: String = "en/moss1", filler: [String] = ["normal", "reverse"]) throws -> Int {
    try #require(MasterSet(catalogSet(cards, id: id, filler: filler))).total - #require(MasterSet(catalogSet([], id: id, filler: filler))).total
}

struct WhatCounts {
    @Test(arguments: [
        (["normal"], 1), (["normal", "reverse"], 2), (["holo", "reverse"], 2),
        // First editions and other printings are the same version.
        (["normal", "normal-shadowless-1st-edition", "normal-shadowless", "normal-1999-2000-copyright", "normal-1st-edition"], 1),
        // Stamped cards, those from a product, errors and decks aren't.
        (["normal", "reverse", "normal-set-logo", "holo-cosmos", "reverse-cosmos", "normal-jason-klaczynski", "holo-1st-edition-scratch-error"], 2),
        // The other finish is from a deck.
        (["holo", "reverse", "normal"], 2),
        // A card that only is something special counts as that, a secret one too.
        (["holo-gold"], 1), (["holo-set-logo", "holo-set-logo-staff"], 1), (["reverse"], 1),
        ([], 1),
    ] as [([String], Int)])
    func placesOfACard(versions: [String], places: Int) throws { #expect(try count([versions]) == places) }

    @Test func everyPatternCounts() throws {
        let card = ["normal", "reverse", "reverse-pokeball", "reverse-masterball", "reverse-energy"]
        #expect(try count(Array(repeating: card, count: 5)) == 25)
    }

    /// Two cards of Jungle are listed as reverse, and Sword & Shield has three with a ball: there were no such cards in the packs.
    @Test func aReverseThatFewerThanFiveCardsHaveDoesntCount() throws {
        let plain = ["holo"], ball = ["normal", "reverse-quickball"], reverse = ["normal", "reverse"]
        func total(_ cards: [[String]]) throws -> Int { try #require(MasterSet(catalogSet(cards, filler: plain))).total - 31 }
        #expect(try total(Array(repeating: ball, count: 4)) == 4 && total(Array(repeating: ball, count: 5)) == 10)
        #expect(try total(Array(repeating: reverse, count: 4)) == 4 && total(Array(repeating: reverse, count: 5)) == 10)
    }

    @Test func inTheLaterEXSetsTheLogoIsOnTheReverse() throws {
        let cards = [["normal", "reverse-set-logo"], ["normal", "normal-set-logo"], ["holo", "holo-set-logo"], ["normal", "reverse", "normal-set-logo"]]
        #expect(try count(cards, id: "en/ex7") == 8)
        // Elsewhere it is a stamp.
        #expect(try count(cards) == 5)
    }
}

struct WhichSetsCanBeCounted {
    private func can(_ set: CatalogSet) -> Bool { MasterSet(set) != nil }

    @Test func aSetWhereNothingIsHoloCant() {
        #expect(can(catalogSet([])))
        #expect(!can(catalogSet([], holo: false)))
        #expect(!can(catalogSet([], filler: ["normal"], holo: false)))
        #expect(!can(CatalogSet(id: "en/moss1", name: "Moss Hollow", releaseDate: nil, official: 0, cards: [])))
    }

    @Test(arguments: ["ja/moss1", "zh-tw/moss1", "zh-cn/moss1"])
    func otherLanguagesCant(id: String) { #expect(!can(catalogSet([], id: id))) }

    @Test func aSetThatLacksCardsCant() {
        #expect(can(catalogSet([], official: 31)) && !can(catalogSet([], official: 32)))
    }

    /// As the POP Series and McDonald's 2021, where both finishes were in the packs.
    @Test func aSetWithManyCardsInBothFinishesCant() {
        let both = ["normal", "holo"], stamped = ["normal-25th-celebration", "holo-25th-celebration"]
        for versions in [both, stamped] {
            #expect(can(catalogSet(Array(repeating: versions, count: 5), more: 24)) && !can(catalogSet(Array(repeating: versions, count: 6), more: 24)))
        }
    }

    @Test func aNewPatternThatWeDontKnowStopsIt() {
        let new = ["normal", "reverse", "reverse-moonball"]
        #expect(can(catalogSet(Array(repeating: new, count: 19))) && !can(catalogSet(Array(repeating: new, count: 20))))
    }

    @Test func itComesBackWhenTheListIsCorrected() throws {
        let catalog = Catalog.inMemory()
        try catalog.store(catalogSet([], holo: false))
        try catalog.markComplete()
        let list = CardList(catalog: catalog), model = SetModel(id: "en/moss1", name: "Moss Hollow", portfolio: portfolio(), list: list)
        #expect(model.listed && model.master == nil && model.progress(of: "en/moss1-001") == nil)
        try catalog.store(catalogSet([]))
        list.changed()
        #expect(model.master?.total == 61)
    }
}

struct WhatWeHave {
    private let ball = ["normal", "reverse", "reverse-pokeball", "normal-1st-edition", "normal-set-logo"]
    private func model(_ owned: Portfolio, _ cards: [[String]]) throws -> SetModel {
        let catalog = Catalog.inMemory()
        try catalog.store(catalogSet(cards))
        try catalog.markComplete()
        return SetModel(id: "en/moss1", name: "Moss Hollow", portfolio: owned, list: CardList(catalog: catalog))
    }
    private func own(_ owned: Portfolio, _ number: Int, _ versions: String...) {
        for version in versions { owned.add(saved(number, ["normal"], set: "en/moss1"), version: version) }
    }
    private func have(_ set: SetModel) throws -> Int { set.owned(of: try #require(set.master)) }

    @Test func aCardWithOneVersion() throws {
        let owned = portfolio(), set = try model(owned, [["normal"]])
        #expect(set.progress(of: "en/moss1-001") == .init(owned: 0, total: 1, missing: ["normal"], uncounted: []))
        own(owned, 1, "normal")
        #expect(try set.progress(of: "en/moss1-001")?.complete == true && have(set) == 1)
    }

    @Test func severalCopiesOfAVersionCountOnce() throws {
        let owned = portfolio(), set = try model(owned, Array(repeating: ball, count: 5))
        own(owned, 1, "normal", "normal", "normal")
        #expect(try have(set) == 1 && set.ownedCount == 1)
        #expect(set.progress(of: "en/moss1-001") == .init(owned: 1, total: 3, missing: ["reverse", "reverse-pokeball"], uncounted: []))
        own(owned, 1, "reverse", "reverse-pokeball")
        #expect(try set.progress(of: "en/moss1-001")?.complete == true && have(set) == 3)
    }

    @Test func aFirstEditionIsTheOrdinaryCardAndBothCountOnce() throws {
        let owned = portfolio(), set = try model(owned, [["normal", "normal-1st-edition"]])
        own(owned, 1, "normal-1st-edition")
        #expect(try set.progress(of: "en/moss1-001") == .init(owned: 1, total: 1, missing: [], uncounted: []) && have(set) == 1)
        own(owned, 1, "normal")
        #expect(try have(set) == 1)
    }

    @Test func normalAndHoloFillTheSamePlace() throws {
        let owned = portfolio(), set = try model(owned, [["holo", "reverse", "normal"]])
        #expect(set.progress(of: "en/moss1-001")?.missing == ["holo", "reverse"])
        own(owned, 1, "normal")
        #expect(set.progress(of: "en/moss1-001") == .init(owned: 1, total: 2, missing: ["reverse"], uncounted: []))
        own(owned, 1, "holo")
        #expect(try have(set) == 1)
    }

    @Test func aVersionThatIsntInTheListOrDoesntCountIsShownButNotCounted() throws {
        let owned = portfolio(), set = try model(owned, [ball])
        own(owned, 1, "normal-set-logo", "holo")
        #expect(set.items(.owned, .init(.number)).count == 1 && set.ownedCount == 1)
        #expect(try have(set) == 0)
        let progress = try #require(set.progress(of: "en/moss1-001"))
        #expect(progress.owned == 0 && progress.missing == ["normal", "reverse"] && Set(progress.uncounted) == ["normal-set-logo", "holo"])
    }

    @Test func aCardThatIsntInTheListIsNeverComplete() throws {
        let owned = portfolio(), set = try model(owned, [ball]), total = set.master?.total
        own(owned, 900, "normal")
        #expect(set.progress(of: "en/moss1-900") == .init(owned: 0, total: 0, missing: [], uncounted: ["normal"]))
        #expect(set.progress(of: "en/moss1-900")?.complete == false)
        #expect(try have(set) == 0 && set.master?.total == total)
    }

    @Test func aCardThatTheListHasNoVersionsOfIsThereWithAnyCopy() throws {
        let owned = portfolio(), set = try model(owned, [[]])
        #expect(set.progress(of: "en/moss1-001")?.complete == false)
        own(owned, 1, "holo")
        #expect(try set.progress(of: "en/moss1-001") == .init(owned: 1, total: 1, missing: [], uncounted: []) && have(set) == 1)
    }

    @Test func conditionsDontMatterAndAChangeIsSeenAtOnce() throws {
        let owned = portfolio(), set = try model(owned, [["normal", "reverse"]])
        own(owned, 1, "normal", "reverse")
        let before = set.totals
        #expect(owned.change(owned.lines(of: "en/moss1-001", first: nil, order: [])[0], .one, .condition("poor")) == .done)
        #expect(try have(set) == 2 && set.totals.cards == before.cards)
        owned.remove(owned.entries[0])
        #expect(try have(set) == 1 && set.progress(of: "en/moss1-001")?.complete == false)
    }
}

struct WhatIsSaidAboutACard {
    private let card = saved(1, ["normal", "reverse", "normal-set-logo"], set: "en/moss1")
    private func progress(missing: [String] = [], uncounted: [String] = []) -> MasterSet.Progress {
        .init(owned: 1, total: 1 + missing.count, missing: missing, uncounted: uncounted)
    }

    @Test func missingVersionsByNameAsLongAsTheyAreFew() {
        #expect(MasterText.missing(progress()) == nil && MasterText.missing(progress(missing: [""])) == nil)
        #expect(MasterText.missing(progress(missing: ["reverse", "reverse-pokeball"])) == "Missing: Reverse, Poké Ball")
        let three = progress(missing: ["reverse", "reverse-pokeball", "reverse-masterball"])
        #expect(MasterText.missing(three) == "Missing: 3 versions")
        #expect(MasterText.missing(three, all: true) == "Missing: Reverse, Poké Ball, Master Ball")
    }

    @Test func whyACardThatWeHaveIsntTicked() {
        #expect(MasterText.uncounted(progress(), of: card) == nil)
        #expect(MasterText.uncounted(progress(uncounted: ["normal-set-logo"]), of: card) == "Not counted: Set Logo")
    }

    @Test func whatVoiceOverSaysOfTheSign() {
        #expect(MasterText.spoken(progress()) == "All versions" && MasterText.spoken(progress(missing: ["reverse"])) == "1 of 2 versions")
        #expect(MasterText.spoken(.init(owned: 0, total: 0, missing: [], uncounted: ["normal"])) == nil)
    }

    @Test func theChoiceIsSavedByItsName() { #expect(SetModel.Count.allCases.map(\.rawValue) == ["cards", "master"]) }
}

/// The time it takes to draw the largest set there could be, 600 versions of 300 cards, in a portfolio of 3,000 entries. Not part of the tests:
///
///     KORTOPIA_MEASURE=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KortopiaKit --filter MasterSetSpeed
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KORTOPIA_MEASURE"] != nil))
struct MasterSetSpeed {
    @Test func measure() throws {
        let catalog = Catalog.inMemory(), set = catalogSet([], more: 299), database = try PortfolioDatabase.inMemory()
        try catalog.store(set)
        try catalog.markComplete()
        for card in set.cards.prefix(200) { for version in card.versions { _ = try database.add(card, version: version) } }
        for number in 1...2_600 { _ = try database.add(saved(number, ["normal"], set: "en/moss2"), version: "normal") }
        let model = SetModel(id: "en/moss1", name: "Moss Hollow", portfolio: portfolio(database, catalog: catalog), list: CardList(catalog: catalog))
        func median(_ work: () -> Void) -> Duration { (0..<51).map { _ in ContinuousClock().measure(work) }.sorted()[25] }
        let first = ContinuousClock().measure { _ = model.master }
        let cards = median { _ = (model.items(.all, .init(.number)), model.ownedCount, model.total, model.totals) }
        let master = median {
            _ = (model.items(.all, .init(.number)), model.ownedCount, model.total, model.totals, model.owned(of: model.master!))
            for card in set.cards.prefix(30) { _ = model.progress(of: card.id) }
        }
        print("600 versions, this Mac, release: as today \(cards), with the master set \(master), working it out once \(first)")
    }
}
