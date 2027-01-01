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
        // A slow build of the index, as on a phone with tens of thousands of cards: the test says when the read begins
        // and when it may finish.
        let (begun, gate) = (Flag(), Gate())
        search.readAllCards = { [catalog] in
            begun.raise()
            await gate.wait()
            return await catalog.allCardsForSearch()
        }
        // The empty-text search at open starts the build in the background, without awaiting it.
        await search.search("")
        #expect(search.finderBuilds == 1)
        await waitUntil { begun.value }
        // Typing while that build is under way shows the spinner.
        let typing = Task { await search.search("pine") }
        await waitUntil { search.loading }
        #expect(search.loading == true)
        gate.open()
        await typing.value
        #expect(search.loading == false && search.cards.map(\.id) == ["en/sv01-001"])
        // A warm index answers at once, without a spinner.
        await search.search("hera")
        #expect(search.loading == false)
        #expect(search.cards.map(\.id) == ["en/sv01-002"])
    }

    @Test func typingWhileTheCatalogChangesDoesNotRebuildPerLetter() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        // A long interval between builds: while somebody types, a stale index is left as it is.
        search.rebuildInterval = .seconds(3600)
        await search.search("p")
        #expect(search.finderBuilds == 1 && search.cards.map(\.id) == ["en/sv01-001"])
        // New sets come in between the letters, as while the sync fetches pages. Each store notes the change.
        var text = "p"
        for (letter, id) in [("i", "en/sv02"), ("n", "en/sv03"), ("e", "en/sv04")] {
            try catalog.store(CatalogSet(id: id, name: "Set \(id)", releaseDate: nil, official: 1, cards: [
                saved("\(id)-001", "Pineco", "001/001", set: "Set \(id)"),
            ]))
            text += letter
            await search.search(text)
            // Every answer comes from the first index, at once: no build is started per letter, and none is waited for.
            #expect(search.finderBuilds == 1)
            #expect(search.cards.map(\.id) == ["en/sv01-001"])
            #expect(search.loading == false)
        }
    }

    @Test func atMostOneBuildAtATime() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        search.rebuildInterval = .milliseconds(0)
        await search.search("pine")
        #expect(search.finderBuilds == 1)
        // A build that waits until the test allows it to finish.
        let (begun, gate) = (Flag(), Gate())
        search.readAllCards = { [catalog] in
            begun.raise()
            await gate.wait()
            return await catalog.allCardsForSearch()
        }
        // The catalog changes: the next search notices and starts one build in the background, answering from the old index.
        try catalog.store(CatalogSet(id: "en/sv02", name: "New", releaseDate: nil, official: 1, cards: [
            saved("sv02-001", "Pineco", "001/001", set: "New"),
        ]))
        await search.search("pine")
        #expect(search.finderBuilds == 2)
        #expect(search.cards.map(\.id) == ["en/sv01-001"])
        await waitUntil { begun.value }
        // More changes and more searches: no second build is started while one is under way, and none is waited for.
        for id in ["en/sv03", "en/sv04"] {
            try catalog.store(CatalogSet(id: id, name: "New", releaseDate: nil, official: 1, cards: [
                saved("\(id)-001", "Pineco", "001/001", set: "New"),
            ]))
            await search.search("pine")
            #expect(search.finderBuilds == 2)
            #expect(search.cards.map(\.id) == ["en/sv01-001"])
            #expect(search.loading == false)
        }
        // The gate opens: the build lands, and searching again finds the new cards.
        gate.open()
        #expect(await searchUntil(search, "pine", where: { $0.contains { $0.id == "en/sv02-001" } }))
    }

    @Test func newCardsAreFoundWhenTheFetchingEnds() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        search.rebuildInterval = .milliseconds(0)
        await search.reload()
        #expect(search.finderBuilds == 1)
        let following = Task { await search.follow(every: .milliseconds(10)) }
        defer { following.cancel() }
        // The fetching brings a new set while the search is open.
        try catalog.store(CatalogSet(id: "en/fern1", name: "Fern Gully", releaseDate: "2026-01-01", official: 1, cards: [
            saved("fern1-001", "Sprig", "001/001", set: "Fern Gully"),
        ], series: "Fern"))
        // A background build is started and lands, without the search being closed.
        await waitUntil { search.finderBuilds >= 2 }
        // Searching again finds the new card.
        #expect(await searchUntil(search, "sprig", where: { $0.map(\.id) == ["en/fern1-001"] }))
    }

    /// A catalog, and a search that has found nothing in it for "sprig", a card that then comes.
    private func searchedInVain() async throws -> (search: CardSearch, arrive: () throws -> Void) {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        await search.reload()
        await search.search("sprig")
        #expect(search.cards == [] && search.searched == "sprig")
        return (search, {
            try catalog.store(CatalogSet(id: "en/fern1", name: "Fern Gully", releaseDate: nil, official: 2, cards: [
                saved("fern1-001", "Sprig", "001/002", set: "Fern Gully"), saved("fern1-002", "Pineco", "002/002", set: "Fern Gully"),
            ]))
        })
    }

    @Test func aSearchWithoutResultsFollowsNewData() async throws {
        let (search, arrive) = try await searchedInVain()
        search.rebuildInterval = .zero
        let following = Task { await search.follow(every: .milliseconds(10)) }
        defer { following.cancel() }
        try arrive()
        // The text is not touched.
        await waitUntil { !search.cards.isEmpty }
        #expect(search.cards.map(\.id) == ["en/fern1-001"] && search.searched == "sprig" && !search.loading)
    }

    @Test func aSearchWithResultsStaysAsItIs() async throws {
        let (search, arrive) = try await searchedInVain()
        search.rebuildInterval = .zero
        await search.search("pineco")
        let following = Task { await search.follow(every: .milliseconds(10)) }
        defer { following.cancel() }
        try arrive()
        await waitUntil { search.finderBuilds >= 2 }
        try await Task.sleep(for: .milliseconds(100))
        // Nothing moves while somebody reads it.
        #expect(search.cards.map(\.id) == ["en/sv01-001"])
    }

    @Test func openingAgainDropsAnOutdatedIndex() async throws {
        let (search, arrive) = try await searchedInVain()
        // No other build would replace it.
        search.rebuildInterval = .seconds(3600)
        try arrive()
        await search.reload()
        #expect(search.cards.map(\.id) == ["en/fern1-001"] && search.finderBuilds == 2)
    }

    @Test func openingAgainDropsAnOutdatedIndexBeingBuilt() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        search.rebuildInterval = .seconds(3600)
        // The first build has read the cards and isn't done.
        let (read, gate) = (Flag(), Gate())
        search.readAllCards = { [catalog] in
            let cards = await catalog.allCardsForSearch()
            read.raise()
            await gate.wait()
            return cards
        }
        await search.search("")
        await waitUntil { read.value }
        search.readAllCards = { [catalog] in await catalog.allCardsForSearch() }
        try catalog.store(CatalogSet(id: "en/fern1", name: "Fern Gully", releaseDate: nil, official: 1, cards: [
            saved("fern1-001", "Sprig", "001/001", set: "Fern Gully"),
        ]))
        await search.reload()
        // It is done now, and comes too late to be used.
        gate.open()
        await search.search("sprig")
        #expect(search.cards.map(\.id) == ["en/fern1-001"] && search.finderBuilds == 2)
    }
}
