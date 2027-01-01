import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private func saved(_ id: String, _ name: String, _ number: String, set: String = "Paldea Evolved") -> SavedCard {
    let id = id.contains("/") ? id : "en/\(id)"
    return SavedCard(id: id, name: name, number: number, setID: String(id.drop { $0 != "/" }.dropFirst().prefix { $0 != "-" }), setName: set,
                     versions: ["normal"])
}

private let pineco = saved("sv02-012", "Pineco", "012/098"), heracross = saved("sv02-044", "Héracross", "#044")
private let other = saved("sv03-012", "Forretress", "12/198", set: "Obsidian Flames")
private let japanese = saved("ja/SV2a-012", "Pineco", "012/165", set: "151")
private let trainer = saved("swsh9tg-TG05", "Eevee", "#TG05", set: "Trainer Gallery")

struct CardSearchTests {
    private let finder = CardFinder([pineco, heracross, other, japanese, trainer])

    private func find(_ text: String, _ language: String = "en", limit: Int = 100) -> [SavedCard] {
        finder.find(text, first: language, limit: limit)
    }

    @Test func byNameNumberAndSet() {
        #expect(find("") == [] && find("  ") == [])
        #expect(find("PINE") == [pineco, japanese])
        #expect(find("hera") == [heracross])
        #expect(find("pineco paldea") == [pineco])
        #expect(find("obsidian 12") == [other])
        #expect(find("pineco flames") == [])
    }

    @Test func leadingZerosDoNotMatter() {
        #expect(find("12/98") == [pineco] && find("012/098") == [pineco] && find("012/98") == [pineco])
        #expect(find("44") == [heracross] && find("#0044") == [heracross])
        #expect(find("12/9") == [pineco])
        #expect(find("tg5") == [trainer] && find("TG05") == [trainer])
        #expect(find("12/198") == [other])
    }

    @Test func aCardInAnotherLanguageByItsLanguageAndSetCode() {
        #expect(find("jap pineco") == [japanese])
        #expect(find("sv2a") == [japanese])
        #expect(find("panese") == [])
    }

    @Test func theNumberFirstThenTheLanguageThenTheStartOfTheName() {
        // The number is 12 for three of them; "012/165" comes after by language.
        let promo = saved("sv04-120", "Aipom", "120/182")
        let finder = CardFinder([promo, pineco, other, japanese])
        #expect(finder.find("12", first: "en") == [other, pineco, japanese, promo])
        #expect(finder.find("12", first: "ja").first == japanese)
        let cards = [saved("a-1", "Old Rod", "1/9"), saved("a-2", "Rod", "2/9"), saved("a-3", "Arrokuda", "3/9")]
        #expect(CardFinder(cards).find("ro", first: "en").map(\.name) == ["Rod", "Arrokuda", "Old Rod"])
    }

    @Test func thenByNameSetAndNumber() {
        let cards = [saved("a-10", "Ditto", "10/99"), saved("a-9", "Ditto", "9/99"), saved("b-1", "Ditto", "1/99", set: "Crown Zenith"),
                     saved("a-3", "Abra", "3/99")]
        #expect(CardFinder(cards).find("/99", first: "en").map(\.id) == ["en/a-3", "en/b-1", "en/a-9", "en/a-10"])
    }

    @Test func noMoreThanTheLimit() {
        let many = (1...200).map { saved("a-\($0)", "Ditto", "\($0)/200") }
        #expect(CardFinder(many).find("ditto", first: "en").count == 100)
        #expect(CardFinder(many).find("ditto", first: "en", limit: 3).map(\.number) == ["1/200", "2/200", "3/200"])
    }

    private func catalog() throws -> Catalog {
        let catalog = Catalog.inMemory()
        try catalog.store(CatalogSet(id: "en/sv01", name: "Scarlet & Violet", releaseDate: nil, official: 198,
                                     cards: [saved("sv01-001", "Pineco", "001/198"), saved("sv01-002", "Heracross", "002/198")]))
        return catalog
    }

    @Test func amongAllCardsOfTheCatalog() async throws {
        let search = CardSearch(catalog: try catalog(), language: "en")
        await search.search("pine")
        #expect(search.cards.map(\.id) == ["en/sv01-001"] && search.searched == "pine" && !search.loading)
        #expect(search.cards.first?.number == "001/198" && search.cards.first?.versions == ["normal"])
        await search.search(" ")
        #expect(search.cards == [] && search.searched == " ")
    }

    @Test func anOlderTextIsDropped() async throws {
        let search = CardSearch(catalog: try catalog(), language: "en")
        let first = Task { await search.search("pine") }
        await Task.yield()
        await search.search("hera")
        await first.value
        #expect(search.searched == "hera" && search.cards.map(\.name) == ["Heracross"] && !search.loading)
    }

    @Test func aCancelledSearchShowsNothing() async throws {
        let search = CardSearch(catalog: try catalog(), language: "en")
        let task = Task { await search.search("pine") }
        task.cancel()
        await task.value
        #expect(search.cards == [] && search.searched == "" && !search.loading)
    }

    @Test func theIndexIsBuiltOnceAndReused() async throws {
        let search = CardSearch(catalog: try catalog(), language: "en")
        await search.search("pine")
        #expect(search.finderBuilds == 1)
        #expect(search.cards.map(\.id) == ["en/sv01-001"])
        // Opening the search again reads the lists anew, but the index is not built again while the catalog is unchanged.
        await search.reload()
        await search.search("pine")
        #expect(search.finderBuilds == 1)
        #expect(search.cards.map(\.id) == ["en/sv01-001"] && search.searched == "pine" && !search.loading)
    }

    @Test func aSetsEnglishNameFindsItsCards() async throws {
        // A Japanese set with its English name, and cards of its own.
        let catalog = Catalog.inMemory()
        try catalog.store(CatalogSet(id: "ja/moss1", name: "コケの谷", releaseDate: "2025-01-24", official: 98, cards: [
            saved("ja/moss1-012", "コイシ", "012/098", set: "コケの谷"),
        ], series: "Moss", names: ["en": "Moss Hollow"]))
        let search = CardSearch(catalog: catalog, language: "en")
        // Typing the set's English name finds its cards. The lists are not filtered by the text.
        await search.search("moss hollow")
        #expect(search.cards.map(\.id) == ["ja/moss1-012"])
    }

    @Test func loadingShowsWhileTheIndexBuilds() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        // A slow build of the index, as on a phone with tens of thousands of cards.
        search.readAllCards = { [catalog] in
            try? await Task.sleep(for: .milliseconds(300))
            return await catalog.allCardsForSearch()
        }
        // The empty-text search at open starts the build in the background, without awaiting it.
        let prebuild = Task { await search.search("") }
        await prebuild.value
        #expect(search.finderBuilds == 1)
        // Typing while that build is under way shows the spinner, as before.
        let typing = Task { await search.search("pine") }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(search.loading == true)
        await typing.value
        #expect(search.loading == false && search.cards.map(\.id) == ["en/sv01-001"])
        // A warm index answers at once, without a spinner.
        let warm = Task { await search.search("hera") }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(search.loading == false)
        await warm.value
        #expect(search.cards.map(\.id) == ["en/sv01-002"])
    }
}
