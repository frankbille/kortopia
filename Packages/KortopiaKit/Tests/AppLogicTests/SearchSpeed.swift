import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

/// How long the search among all cards takes with 60,000 invented cards, before and after the series and other names,
/// and the whole time from opening the search to the first result with the cards on disk. Not part of the tests:
///
///     KORTOPIA_MEASURE=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KortopiaKit --filter SearchSpeed
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KORTOPIA_MEASURE"] != nil))
struct SearchSpeed {
    @Test func measure() {
        let (plain, rich, _, _) = invented()
        #expect(plain.count == 60_000)
        let clock = ContinuousClock()
        let texts = ["pebblit", "12", "set 3 12", "ba", "s10", "012/150", "ko pa", "set 39"]
        func measure(_ make: () -> CardFinder) -> (build: Duration, median: Duration, slowest: Duration) {
            var finder: CardFinder!
            let build = clock.measure { finder = make() }
            var times: [Duration] = []
            for text in texts {
                for _ in 0..<3 { times.append(clock.measure { _ = finder.find(text, first: "en") }) }
            }
            times.sort()
            return (build, times[times.count / 2], times.last!)
        }
        let before = measure { CardFinder(plain) }
        let after = measure { CardFinder(rich) }
        print("""
            60,000 cards, this Mac, release:
            without series and names (as before): finder built in \(before.build), searches median \(before.median), slowest \(before.slowest)
            with series and names (now): finder built in \(after.build), searches median \(after.median), slowest \(after.slowest)
            """)
    }

    /// The whole time from opening the search to the first result, with the 60,000 cards on disk as the app keeps
    /// them: reading the lists of sets, reading every card with its series and other names, building the finder
    /// once, and the first search.
    @Test func wholeOpenToFirstResult() async throws {
        let (_, _, sets, cardNames) = invented()
        let folder = FileManager.default.temporaryDirectory.appending(path: "search-speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let catalog = try Catalog(folder: folder)
        for set in sets { try catalog.store(set, cardNames: cardNames) }
        let clock = ContinuousClock()
        // The parts, each on its own.
        let listsRead = clock.measure { _ = catalog.setInfos() }
        let cardsReadStart = clock.now
        let allCards = await catalog.allCardsForSearch()
        let cardsRead = cardsReadStart.duration(to: clock.now)
        let finderBuild = clock.measure { _ = CardFinder(allCards) }
        // The whole path, as opening the search and typing does it.
        let search = CardSearch(catalog: catalog, language: "en")
        let opened = clock.now
        await search.reload()
        let listed = clock.now
        let word = sets[0].cards[0].name
        await search.search(word)
        let first = clock.now
        print("""
            60,000 cards on disk, this Mac, release:
            the lists of sets read in \(listsRead), every card with series and names read in \(cardsRead), the finder built in \(finderBuild)
            from opening the search to the first result:
            opening (the lists read, the finder started): \(opened.duration(to: listed))
            the first result after typing "\(word)": \(listed.duration(to: first))
            whole: \(opened.duration(to: first))
            """)
        #expect(search.searched == word && !search.loading && !search.cards.isEmpty)
        try? FileManager.default.removeItem(at: folder)
    }
}

/// 60,000 invented cards in four languages: as plain cards, with series and other names, grouped as sets for
/// storing on disk, and the cards' other names.
private func invented() -> (plain: [SavedCard], rich: [CatalogCard], sets: [CatalogSet], cardNames: [String: [String: String]]) {
    let syllables = "ba be bi bo da de du fa fe go ka ki ko la le li lo ma me mi mo na ne no pa pe pi ra re ri ro sa se so ta te ti to va ve".split(separator: " ")
    var dice = Dice(state: 7)
    func name() -> String { (0..<3).map { _ in syllables.randomElement(using: &dice)! }.joined().capitalized }
    let sizes = ["en": 30_000, "ja": 15_000, "zh-tw": 8_000, "zh-cn": 7_000]
    var plain: [SavedCard] = [], rich: [CatalogCard] = [], sets: [CatalogSet] = [], cardNames: [String: [String: String]] = [:]
    for (language, count) in sizes {
        var cards: [SavedCard] = []
        for index in 0..<count {
            let set = index / 150, number = index % 150 + 1
            let card = SavedCard(id: "\(language)/s\(set)-\(String(format: "%03d", number))", name: name(),
                                 number: "\(String(format: "%03d", number))/150", setID: "s\(set)", setName: "Set \(set)",
                                 versions: ["normal", "reverse"])
            plain.append(card)
            cards.append(card)
            rich.append(CatalogCard(card: card, series: "Series \(set / 10)", names: ["Other \(number)"], setNames: ["Setname \(set)"]))
            cardNames[card.id] = ["en": "Other \(number)"]
            if cards.count == 150 || index == count - 1 {
                sets.append(CatalogSet(id: "\(language)/s\(set)", name: "Set \(set)", releaseDate: nil, official: 150, cards: cards,
                                       series: "Series \(set / 10)", names: ["en": "Setname \(set)"]))
                cards = []
            }
        }
    }
    return (plain, rich, sets, cardNames)
}

private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
