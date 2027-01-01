import Foundation
import KortopiaKit
import Testing
@testable import AppLogic
@testable import KortopiaKit

private func saved(_ id: String, _ name: String, _ number: String, set: String, setID: String? = nil) -> SavedCard {
    let full = id.contains("/") ? id : "en/\(id)"
    let language = full.prefix { $0 != "/" }
    let ref = full.dropFirst(language.count + 1)
    return SavedCard(id: full, name: name, number: number, setID: setID ?? String(ref.prefix { $0 != "-" }), setName: set, versions: ["normal"])
}

/// Three sets: two in the series "Moss", one in English and one in Japanese with the set's and a card's English name, and a promo set
/// without a series or a date.
private func catalog() throws -> Catalog {
    let catalog = Catalog.inMemory()
    try catalog.store(CatalogSet(id: "en/moss1", name: "Moss Hollow", releaseDate: "2025-03-14", official: 98, cards: [
        saved("moss1-012", "Pebblit", "012/098", set: "Moss Hollow"), saved("moss1-034", "Fernox", "034/098", set: "Moss Hollow"),
    ], series: "Moss"))
    try catalog.store(CatalogSet(id: "ja/moss1", name: "コケの谷", releaseDate: "2025-01-24", official: 98, cards: [
        saved("ja/moss1-012", "コイシ", "012/098", set: "コケの谷"),
    ], series: "Moss", names: ["en": "Moss Hollow"]), cardNames: ["ja/moss1-012": ["en": "Pebblit"]])
    try catalog.store(CatalogSet(id: "en/svp", name: "SVP Black Star Promos", releaseDate: nil, official: 0, cards: [
        saved("svp-044", "Charmander", "#044", set: "SVP Black Star Promos"),
    ]))
    try catalog.markComplete()
    return catalog
}

struct CardSearchChoicesTests {
    @Test func findsTheSeriesAndTheOtherNames() async throws {
        let search = CardSearch(catalog: try catalog(), language: "en")
        // The series, as a word among others: "pebblit 12 hollow".
        await search.search("pebblit 12 moss")
        #expect(Set(search.cards.map(\.id)) == ["en/moss1-012", "ja/moss1-012"])
        // The set's name in another language finds its cards too.
        await search.search("hollow")
        #expect(Set(search.cards.map(\.id)) == ["en/moss1-012", "en/moss1-034", "ja/moss1-012"])
        // A card in another language by its English name, and by its own name.
        await search.search("pebblit")
        #expect(Set(search.cards.map(\.id)) == ["en/moss1-012", "ja/moss1-012"])
        await search.search("コイシ")
        #expect(search.cards.map(\.id) == ["ja/moss1-012"])
        // A set without a series is found by its name, as before.
        await search.search("charmander")
        #expect(search.cards.map(\.id) == ["en/svp-044"])
        // The series alone finds a card, when no name of the set has the word.
        let alone = Catalog.inMemory()
        try alone.store(CatalogSet(id: "en/fern1", name: "Fern Gully", releaseDate: "2025-05-02", official: 1, cards: [
            saved("fern1-001", "Sprig", "001/001", set: "Fern Gully"),
        ], series: "Moss"))
        try alone.markComplete()
        let bySeries = CardSearch(catalog: alone, language: "en")
        await bySeries.search("moss")
        #expect(bySeries.cards.map(\.id) == ["en/fern1-001"])
    }

    @Test func theListsAreReadAndOrdered() async throws {
        let search = CardSearch(catalog: try catalog(), language: "en")
        #expect(search.series.isEmpty && search.sets.isEmpty)
        await search.reload()
        // One series, A to Z; the set without one isn't in the list.
        #expect(search.series.map(\.name) == ["Moss"] && search.series[0].sets == 2)
        // All sets: newest first, the one without a date last.
        #expect(search.sets.map(\.id) == ["en/moss1", "ja/moss1", "en/svp"])
        #expect(search.sets[1].language == "ja" && search.sets[1].code == "moss1" && search.sets[1].name == "コケの谷")
        // The English name is kept for a set not in English, and dropped for one in English.
        #expect(search.sets[1].englishName == "Moss Hollow" && search.sets[0].englishName == nil && search.sets[2].englishName == nil)
        // With a series chosen, only its sets are listed, and the set choice goes with a new series.
        await search.choose(series: "Moss")
        #expect(search.sets.map(\.id) == ["en/moss1", "ja/moss1"] && search.chosenSeries == "Moss")
        await search.choose(series: nil)
        #expect(search.sets.count == 3 && search.chosenSeries == nil)
    }

    @Test func theSameNameInTwoLanguagesIsTwoSets() async throws {
        let catalog = Catalog.inMemory()
        for language in ["en", "ja"] {
            try catalog.store(CatalogSet(id: "\(language)/moss1", name: "Moss Hollow", releaseDate: "2025-03-14", official: 98, cards: [
                saved("\(language)/moss1-012", "Pebblit", "012/098", set: "Moss Hollow"),
            ], series: "Moss"))
        }
        try catalog.markComplete()
        let search = CardSearch(catalog: catalog, language: "en")
        await search.reload()
        #expect(search.series.map(\.name) == ["Moss"] && search.series[0].sets == 2)
        #expect(search.sets.map(\.id) == ["en/moss1", "ja/moss1"])
        #expect(search.sets.map(\.language) == ["en", "ja"]) // told apart by the language
    }

    @Test func setsWithoutADateComeLastAlphabetically() async throws {
        let catalog = Catalog.inMemory()
        for (id, name, day) in [("en/b", "Beta", nil as String?), ("en/a", "Alpha", nil), ("en/c", "Gamma", "2030-01-01"), ("en/d", "Delta", "2029-01-01")] {
            try catalog.store(CatalogSet(id: id, name: name, releaseDate: day, official: 1, cards: [
                saved("\(id)-001", "One", "001/001", set: name),
            ], series: "S"))
        }
        try catalog.markComplete()
        let search = CardSearch(catalog: catalog, language: "en")
        await search.reload()
        #expect(search.sets.map(\.id) == ["en/c", "en/d", "en/a", "en/b"])
    }

    @Test func aChosenSetShowsAllItsCardsInNumberOrder() async throws {
        let catalog = Catalog.inMemory()
        // Unpadded numbers, so that the order by id isn't the order by number: "big-10" sorts before "big-2" as text.
        let cards = (1...150).map { saved("big-\($0)", "Card \($0)", "\($0)/150", set: "Big") }
        try catalog.store(CatalogSet(id: "en/big", name: "Big", releaseDate: "2030-01-01", official: 150, cards: cards, series: "Big Series"))
        try catalog.store(CatalogSet(id: "en/other", name: "Other", releaseDate: "2030-01-01", official: 1, cards: [
            saved("other-001", "Pebblit", "001/001", set: "Other"),
        ], series: "Big Series"))
        try catalog.markComplete()
        let search = CardSearch(catalog: catalog, language: "en")
        await search.reload()
        let big = try #require(search.sets.first { $0.id == "en/big" })
        await search.choose(set: big)
        // All 150, not the 100 a text search shows, in number order.
        #expect(search.cards.count == 150)
        #expect(search.cards.map(\.number) == (1...150).map { "\($0)/150" })
        // Typing narrows it within the set, still without the limit of 100.
        await search.search("card")
        #expect(search.cards.count == 150)
        await search.search("pebblit")
        #expect(search.cards == []) // the other set's card isn't in the chosen one
        // Without a set, the same text is limited to 100.
        await search.choose(set: nil)
        await search.search("card")
        #expect(search.cards.count == 100)
    }

    @Test func aChosenSeriesNarrowsTheSearch() async throws {
        let search = CardSearch(catalog: try catalog(), language: "en")
        await search.reload()
        await search.choose(series: "Moss")
        await search.search("pebblit")
        #expect(Set(search.cards.map(\.id)) == ["en/moss1-012", "ja/moss1-012"])
        await search.search("charmander")
        #expect(search.cards == []) // the promo set has no series
        await search.choose(series: nil)
        await search.search("charmander")
        #expect(search.cards.map(\.id) == ["en/svp-044"])
    }

    @Test func aSetRemovedWhileItIsChosen() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        await search.reload()
        let moss = try #require(search.sets.first { $0.id == "en/moss1" })
        await search.choose(set: moss)
        #expect(search.cards.count == 2)
        // The sync removes the set while it is chosen. Written directly, and noted as the sync's save does.
        try await catalog.db.write { db in
            try db.execute(sql: "DELETE FROM card WHERE setID = 'en/moss1'")
            try db.execute(sql: "DELETE FROM cardSet WHERE id = 'en/moss1'")
        }
        catalog.noteChange()
        await search.reload()
        // The choice is kept, to be taken away, and gives no cards; nothing breaks.
        #expect(search.chosenSet?.id == "en/moss1" && search.cards == [])
        #expect(search.sets.allSatisfy { $0.id != "en/moss1" })
        // A text is still narrowed to the chosen set, which is gone: nothing, until the choice is taken away.
        await search.search("pebblit")
        #expect(search.cards == [])
        await search.choose(set: nil)
        await search.search("pebblit")
        #expect(search.cards.map(\.id) == ["ja/moss1-012"])
        await search.search("")
        #expect(search.cards == [] && search.chosenSet == nil)
    }

    @Test func aSearchWhileTheSyncWrites() async throws {
        // A file-backed catalog, as the app has it, so that reads and writes can overlap.
        let folder = FileManager.default.temporaryDirectory.appending(path: "CardSearchChoicesTests-\(UUID().uuidString)")
        let catalog = try Catalog(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        try catalog.store(CatalogSet(id: "en/moss1", name: "Moss Hollow", releaseDate: "2025-03-14", official: 98, cards: [
            saved("moss1-012", "Pebblit", "012/098", set: "Moss Hollow"),
        ], series: "Moss"))
        try catalog.markComplete()
        let search = CardSearch(catalog: catalog, language: "en")
        await search.reload()
        // The sync writes new sets while searches and reloads run, as while the app is used. Each set is one transaction.
        let sets = (0..<15).map { index in
            CatalogSet(id: "en/new\(index)", name: "New \(index)", releaseDate: "2026-01-01", official: 1, cards: [
                saved("new\(index)-001", "Pebblit \(index)", "001/001", set: "New \(index)"),
            ], series: "Moss")
        }
        let writing = Task.detached {
            for set in sets { try catalog.store(set) }
        }
        var counts: [Int] = []
        for _ in 0..<15 {
            await search.search("pebblit")
            counts.append(search.cards.count)
            await search.reload()
        }
        try await writing.value
        // Nothing broke: every answer had at least the first card, and no answer came from half a written set.
        #expect(counts.allSatisfy { $0 >= 1 && $0 <= 16 })
        // After a reload every written card is found and listed.
        await search.reload()
        #expect(search.sets.count == 16 && search.series.first?.sets == 16)
        await search.search("pebblit")
        #expect(search.cards.count == 16)
    }

    @Test func loadingShowsWhileASetIsRead() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        // A slow read of a set's cards: the test says when it begins and when it may finish.
        let (begun, gate) = (Flag(), Gate())
        search.readSet = { [catalog] id in
            begun.raise()
            await gate.wait()
            return await Task.detached(priority: .userInitiated) { catalog.set(id) }.value
        }
        await search.reload()
        let moss = try #require(search.sets.first { $0.id == "en/moss1" })
        let choosing = Task { await search.choose(set: moss) }
        await waitUntil { begun.value }
        // The read is under way: the list says so, instead of showing the empty-set message.
        #expect(search.loading == true)
        gate.open()
        await choosing.value
        #expect(search.loading == false)
        #expect(search.cards.map(\.number) == ["012/098", "034/098"])
        // From the cache there is nothing to wait for.
        await search.search("")
        #expect(search.loading == false && search.cards.count == 2)
    }

    @Test func anOpenSearchFollowsNewData() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        search.rebuildInterval = .milliseconds(0)
        await search.reload()
        #expect(search.finderBuilds == 1)
        await search.search("pebblit")
        let shown = search.cards.map(\.id)
        #expect(shown.count == 2)
        let following = Task { await search.follow(every: .milliseconds(10)) }
        defer { following.cancel() }
        // New data comes while the search is open: a set in a new series.
        try catalog.store(CatalogSet(id: "en/fern1", name: "Fern Gully", releaseDate: "2026-01-01", official: 1, cards: [
            saved("fern1-001", "Sprig", "001/001", set: "Fern Gully"),
        ], series: "Fern"))
        // The lists follow live.
        await waitUntil { search.series.contains { $0.name == "Fern" } }
        #expect(search.sets.contains { $0.id == "en/fern1" })
        // Following rebuilds the index in the background. The cards shown are not searched again when it lands.
        await waitUntil { search.finderBuilds >= 2 }
        #expect(search.cards.map(\.id) == shown)
        // Searching again finds the new card, without closing and reopening the search.
        #expect(await searchUntil(search, "sprig", where: { $0.map(\.id) == ["en/fern1-001"] }))
    }

    /// A page of the sync saves a new set and a new card, and the open search hears of it: the lists follow, the index is
    /// rebuilt in the background, and searching again finds the card. Without the save noting the change, nothing follows.
    @Test func aSyncTellsTheOpenSearchAboutNewCards() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        search.rebuildInterval = .milliseconds(0)
        await search.reload()
        #expect(search.finderBuilds == 1)
        let following = Task { await search.follow(every: .milliseconds(10)) }
        defer { following.cancel() }
        // The sync saves a page, as the engine does: a new set with a new card.
        _ = try await CardFeed(catalog: catalog, languages: ["en"]).save(.init(
            cursor: "c", more: true,
            sets: [.init(id: "en/fern1", name: "Fern Gully", releaseDate: "2026-01-01", official: 1,
                         series: "Fern", names: nil)],
            cards: [.init(id: "en/fern1-001", set: "en/fern1", name: "Sprig", number: "001", versions: ["normal"],
                          images: .init(small: nil, large: nil), printed: nil, illustrator: nil, reprinted: nil,
                          stamped: nil, names: nil)],
            removedSets: [], removedCards: []))
        // The lists follow live.
        await waitUntil { search.series.contains { $0.name == "Fern" } }
        #expect(search.sets.contains { $0.id == "en/fern1" })
        // The index is rebuilt in the background, and searching again finds the new card, without reopening the search.
        #expect(await searchUntil(search, "sprig", where: { $0.map(\.id) == ["en/fern1-001"] }))
        #expect(search.finderBuilds >= 2)
    }

    @Test func aChangeDropsTheCardsOfAChosenSet() async throws {
        let catalog = try catalog()
        let search = CardSearch(catalog: catalog, language: "en")
        await search.reload()
        let moss = try #require(search.sets.first { $0.id == "en/moss1" })
        await search.choose(set: moss)
        #expect(search.cards.count == 2)
        let following = Task { await search.follow(every: .milliseconds(10)) }
        defer { following.cancel() }
        // Another card comes into the chosen set while it is open.
        try catalog.store(CatalogSet(id: "en/moss1", name: "Moss Hollow", releaseDate: "2025-03-14", official: 98, cards: [
            saved("moss1-012", "Pebblit", "012/098", set: "Moss Hollow"), saved("moss1-034", "Fernox", "034/098", set: "Moss Hollow"),
            saved("moss1-050", "Newmon", "050/098", set: "Moss Hollow"),
        ], series: "Moss"))
        // The lists follow, and with them the cached cards are dropped.
        await waitUntil { search.sets.first { $0.id == "en/moss1" }?.cards == 3 }
        // The cards shown do not jump while somebody reads them.
        #expect(search.cards.count == 2)
        // The next look at the set reads its cards anew.
        await search.search("")
        #expect(search.cards.map(\.number) == ["012/098", "034/098", "050/098"])
    }

    @Test func anOlderAnswerNeverComesLast() async throws {
        let search = CardSearch(catalog: try catalog(), language: "en")
        await search.reload()
        // Quick typing: the answer to the older text is dropped.
        let first = Task { await search.search("pebblit") }
        await Task.yield()
        await search.search("fernox")
        await first.value
        #expect(search.searched == "fernox" && search.cards.map(\.name) == ["Fernox"])
        // And a choice made while a search runs wins over it.
        let second = Task { await search.search("pebblit") }
        await Task.yield()
        await search.choose(series: "Moss")
        await second.value
        #expect(search.chosenSeries == "Moss")
        #expect(search.searched == "pebblit" && Set(search.cards.map(\.id)) == ["en/moss1-012", "ja/moss1-012"])
    }
}
