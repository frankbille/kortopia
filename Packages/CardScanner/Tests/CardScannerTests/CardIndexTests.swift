import Foundation
import Testing
@testable import CardScanner

private let dim = 4

/// A unit vector along one axis, or between two.
private func unit(_ axes: Int...) -> [Float] {
    var v = [Float](repeating: 0, count: dim)
    for a in axes { v[a] = 1 / Float(axes.count).squareRoot() }
    return v
}

private func entry(_ id: String, refs: [String], printed: String? = nil) -> CardEntry {
    CardEntry(id: id, name: "Name \"\(id)\"", number: "001", refs: refs, printed: printed, versions: ["normal", "reverse"], image: "https://example.com/\(id)")
}

private func folder(_ sets: [(CardSet, [Float])]) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    for (set, values) in sets {
        let dir = url.appendingPathComponent(set.language)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try set.encoded().write(to: dir.appendingPathComponent("\(set.id).json"))
        try Prints.encode(values, dim: dim).write(to: dir.appendingPathComponent("\(set.id).prints"))
    }
    try Data("notes".utf8).write(to: url.appendingPathComponent("README.md"))
    return url
}

private let new = CardSet(id: "aa", name: "New", releaseDate: "2025-01-01", language: "en", official: 198,
                          cards: [entry("aa-1", refs: ["aa-1", "x"], printed: "1/198"), entry("aa-2", refs: [], printed: "SVP 2")])
private let old = CardSet(id: "zz", name: "Old", releaseDate: "2023-01-01", language: "en", official: 0, cards: [entry("zz-1", refs: ["zz-1"])])
private let newValues = unit(0) + unit(0) + unit(1) + unit(1)
private let oldValues = unit(2) + unit(2)

struct IndexFiles {
    @Test func roundTrip() throws {
        let dir = try folder([(new, newValues), (old, oldValues)])
        let index = try CardIndex(directory: dir)
        #expect(index.cards.map(\.id) == ["en/zz-1", "en/aa-1", "en/aa-2"])  // oldest set first
        let c = try #require(index.card(id: "en/aa-1"))
        #expect(c == new.card(new.cards[0]))
        #expect(!c.numberOnRight && index.cards[0].numberOnRight == false)
        #expect(c.language == "en" && c.setID == "aa" && c.setName == "New" && c.displayNumber == "001/198")
        #expect(index.cards[0].displayNumber == "#001")
        #expect(index.numberOnly == ["SVP 2": index.cards[2]])
        #expect(index.setSizes == [198])
        #expect(index.barePrinted == ["SVP 2"])
        #expect(index.dim == dim)
        #expect(zip(index.values, oldValues + newValues).allSatisfy { abs($0 - $1) < 0.001 })
    }

    @Test func halfPrecisionKeepsValues() throws {
        let values = (0..<dim * 2 * 3).map { Float(sin(Double($0))) / 3 }
        let back = try Prints.decode(Prints.encode(values, dim: dim), file: "t")
        #expect(back.rows == 3 && back.dim == dim)
        #expect(zip(back.values, values).allSatisfy { abs($0 - $1) < 0.0005 })
        #expect(try Prints.decode(Prints.encode([], dim: dim), file: "t").rows == 0)
    }

    @Test(arguments: [
        "truncated", "not prints", "too few rows", "bad json", "no prints", "no json", "old geometry", "wrong folder",
    ])
    func brokenFilesThrow(how: String) throws {
        let dir = try folder([(new, newValues), (old, oldValues)])
        let json = dir.appendingPathComponent("en/zz.json"), prints = dir.appendingPathComponent("en/zz.prints")
        switch how {
        case "truncated": try Data(contentsOf: prints).dropLast(3).write(to: prints)
        case "not prints": try Data(repeating: 7, count: 40).write(to: prints)
        case "too few rows": try Prints.encode([], dim: dim).write(to: prints)
        case "bad json": try Data("{".utf8).write(to: json)
        case "no prints": try FileManager.default.removeItem(at: prints)
        case "no json": try FileManager.default.removeItem(at: json)
        case "old geometry":
            var set = old
            set.geometry = 0
            try set.encoded().write(to: json)
        default:
            var set = old
            set.language = "ja"
            try set.encoded().write(to: json)
        }
        #expect(throws: CardDataError.self) { try CardIndex(directory: dir) }
    }

    @Test func noDataThrows() throws {
        #expect(throws: CardDataError.self) { try CardIndex(directory: try folder([])) }
    }
}

/// The bytes of the fingerprints alone, as the app has them.
private func rows(_ values: [Float]) -> Data { Prints.encode(values, dim: dim).dropFirst(Prints.headerSize) + Data() }

struct SeveralLanguagesInTheIndex {
    private let en = card("a", printed: "1/198"), other = card("b", printed: "2/198"), ja = card("a", printed: "1/198", language: "ja")

    private func index() throws -> CardIndex {
        try CardIndex([
            .init(language: "en", cards: [en, other], prints: rows(unit(0) + unit(1) + unit(2) + unit(2)), owners: [0, 1]),
            .init(language: "ja", cards: [ja], prints: rows(unit(0) + unit(3)), owners: [0]),
        ], dim: dim)
    }

    @Test func eachIsSearchedByItself() throws {
        let found = try index().search(art: unit(0), full: unit(3))
        #expect(found.map { $0.map(\.card) } == [[en, other], [ja]])
        #expect(found[1][0].similarity == 1)
    }

    @Test func theSameArtworkIsFoundInTheOthers() throws {
        #expect(try index().sharingArtwork(en) == [ja])
        #expect(try index().sharingArtwork(ja) == [en])
        #expect(try index().sharingArtwork(other) == [])
    }

    @Test func fewerFingerprintsThanCardsThrow() {
        #expect(throws: CardDataError.self) {
            try CardIndex([.init(language: "en", cards: [en, other], prints: rows(unit(0) + unit(1)), owners: [0, 1])], dim: dim)
        }
    }

    @Test func anEmptyIndexFindsNothing() throws {
        #expect(try CardIndex([], dim: dim).search(art: unit(0), full: unit(0)).isEmpty)
        #expect(try CardIndex([.init(language: "ja", cards: [], prints: Data(), owners: [])], dim: dim).search(art: unit(0), full: unit(0)) == [[]])
    }
}

struct SearchOrder {
    @Test func bestFirstByMeanOfBothPrintsAndBestImage() throws {
        let cards = [card("a"), card("b"), card("none", pictured: false)]
        // a: a poor image and one that matches the artwork only; b: matches both halves. The best of all is nobody's any more.
        let values = unit(3) + unit(3) + unit(0) + unit(3) + unit(0) + unit(0) + unit(0, 1) + unit(0, 1)
        let part = CardIndex.Language(language: "en", cards: cards, prints: rows(values), owners: [0, 0, -1, 1])
        let found = try CardIndex([part], dim: dim).search(art: unit(0), full: unit(0))[0]
        #expect(found.map(\.card.id) == ["en/b", "en/a", "en/none"])
        #expect(abs(found[0].similarity - 0.7071) < 0.001)
        #expect(found[1].similarity == 0.5)
    }

    @Test func tiesKeepTheOrderOfTheIndexAndLimitApplies() throws {
        let cards = (0..<40).map { card("\($0)") }
        let index = try CardIndex(cards: cards, values: cards.flatMap { _ in unit(0) + unit(0) }, dim: dim)
        #expect(index.search(art: unit(0), full: unit(0))[0].map(\.card) == Array(cards.prefix(25)))
    }
}

struct SimilarityOfOneCard {
    /// `similarity(of:)` must give the same as `search` for every card, not only the first in a piece.
    /// Several cards share one piece; reading the wrong offset would give another card's picture.
    @Test func sameAsSearchForEveryCard() throws {
        let cards = [card("a"), card("b"), card("c"), card("d")]
        // Each card has one row: art then full. Distinct vectors so a wrong offset is caught.
        let values = unit(0) + unit(0) + unit(1) + unit(1) + unit(2) + unit(2) + unit(3) + unit(3)
        let index = try CardIndex(cards: cards, values: values, dim: dim)
        let art = unit(0), full = unit(0)
        let found = index.search(art: art, full: full)[0]
        for candidate in found {
            let direct = try #require(index.similarity(of: candidate.card, art: art, full: full))
            #expect(abs(direct - candidate.similarity) < 0.001, "card \(candidate.card.id): direct \(direct) != search \(candidate.similarity)")
        }
    }

    /// Several cards in one piece: the offset must find each card's own row, not another card's.
    @Test func cardStartingMidPiece() throws {
        let cards = [card("a"), card("b"), card("c"), card("d")]
        // Four cards, one row each (art then full), all in one piece.
        let values = unit(0) + unit(0) + unit(1) + unit(1) + unit(2) + unit(2) + unit(3) + unit(3)
        let index = try CardIndex(cards: cards, values: values, dim: dim)
        // Query that matches card c's row exactly.
        let art = unit(2), full = unit(2)
        let found = index.search(art: art, full: full)[0]
        for candidate in found {
            let direct = try #require(index.similarity(of: candidate.card, art: art, full: full))
            #expect(abs(direct - candidate.similarity) < 0.001, "card \(candidate.card.id): direct \(direct) != search \(candidate.similarity)")
        }
        // Card c must be the best match, and its direct similarity must be 1.
        #expect(found[0].card == cards[2])
        #expect(abs(found[0].similarity - 1) < 0.001)
    }
}

struct SharedArtwork {
    @Test func cardsWithAlikeArtworkWhateverTheRestLooksLike() throws {
        // a, b: the same artwork on different cards; c: the same card around another artwork.
        let cards = [card("a"), card("b"), card("c")]
        let values = unit(0) + unit(1) + unit(0) + unit(2) + unit(3) + unit(1)
        let index = try CardIndex(cards: cards, values: values, dim: dim)
        #expect(index.sharingArtwork(cards[0]) == [cards[1]])
        #expect(index.sharingArtwork(cards[0]) == [cards[1]])  // remembered
        #expect(index.sharingArtwork(cards[2]) == [])
    }

    @Test func lessIsNeededOfTwoCardsWithTheSameName() throws {
        func named(_ id: String, _ name: String, printed: String? = nil) -> Card {
            Card(id: "en/\(id)", name: name, number: id, setID: "s", setName: "S", official: 9, printed: printed)
        }
        let cards = [named("a", "Mewtwo-EX", printed: "1/9"), named("b", "Mewtwo EX", printed: "2/9"), named("c", "Mew", printed: "1/9"),
                     named("d", "Mewtwo EX", printed: "1/9")]
        // b and c are 0.85 like a; d, a's reprint, looks quite different.
        let like: [Float] = [0.85, (1 - 0.85 * 0.85 as Float).squareRoot(), 0, 0]
        let index = try CardIndex(cards: cards, values: unit(0) + unit(0) + like + unit(0) + like + unit(0) + unit(3) + unit(0), dim: dim)
        #expect(index.sharingArtwork(cards[0]) == [cards[3], cards[1]])
    }

    @Test func lessStillOfTwoThatAreKnownToBePrintedAgain() throws {
        func copy(_ id: String, reprinted: Bool) -> Card {
            Card(id: "en/\(id)", name: "Magnemite", number: id, setID: "s", setName: "S", official: 9, printed: "\(id)/9",
                 reprinted: reprinted)
        }
        let cards = [copy("1", reprinted: true), copy("2", reprinted: true), copy("3", reprinted: false)]
        let like: [Float] = [0.7, (1 - 0.7 * 0.7 as Float).squareRoot(), 0, 0]
        let index = try CardIndex(cards: cards, values: unit(0) + unit(0) + like + unit(0) + like + unit(0), dim: dim)
        #expect(index.sharingArtwork(cards[0]) == [cards[1]])
    }

    @Test func cardsDrawnByTwoPeopleNeedMoreThanTheSameName() throws {
        func ivysaur(_ id: String, by illustrator: String?) -> Card {
            Card(id: "en/\(id)", name: "Ivysaur", number: id, setID: "s", setName: "S", official: 9, printed: "\(id)/9",
                 illustrator: illustrator)
        }
        let cards = [ivysaur("1", by: "Ken Sugimori"), ivysaur("2", by: "mashu"), ivysaur("3", by: "ken sugimori"), ivysaur("4", by: nil),
                     ivysaur("5", by: "mashu")]
        let like: [Float] = [0.85, (1 - 0.85 * 0.85 as Float).squareRoot(), 0, 0]
        let near: [Float] = [0.95, (1 - 0.95 * 0.95 as Float).squareRoot(), 0, 0]
        let values = [unit(0), like, like, like, near].flatMap { $0 + unit(0) }
        let index = try CardIndex(cards: cards, values: values, dim: dim)
        #expect(index.sharingArtwork(cards[0]) == [cards[4], cards[2], cards[3]])  // 2 is by another, but 5 is very alike
    }

    @Test func manyCardsAreSearchedInPieces() throws {
        let cards = (0..<700).map { card("\($0)") }
        let index = try CardIndex(cards: cards, values: cards.indices.flatMap { unit($0 == 600 ? 1 : 0) + unit($0 == 600 ? 1 : 0) }, dim: dim)
        #expect(index.search(art: unit(1), full: unit(1))[0].first?.card == cards[600])
        #expect(index.values.count == 700 * dim * 2)
    }
}

struct AmbiguousNumbers {
    @Test func aNumberThatTwoCardsPrintIsNeverEnough() throws {
        let cards = [card("a", printed: "SH1", pictured: false), card("b", printed: "SH1", pictured: false),
                     card("c", printed: "SH2", pictured: false), card("d", printed: "SH2"), card("e", printed: "SH3", pictured: false)]
        let index = try CardIndex(cards: cards, values: unit(0) + unit(0), dim: dim)
        #expect(index.numberOnly == ["SH3": cards[4]])
    }
}

struct CardsByPrintedNumber {
    private let tw = card("x", printed: "7/165", language: "zh-tw"), cn = card("x", printed: "7/165", language: "zh-cn")
    private let other = card("y", printed: "8/165", language: "zh-cn"), en = card("x", printed: "7/165")

    private func index() throws -> CardIndex {
        try CardIndex(cards: [tw, cn, other, en], values: [tw, cn, other, en].flatMap { _ in unit(0) + unit(0) }, dim: dim)
    }

    @Test func allCardsWithTheNumber() throws {
        let index = try index()
        #expect(Set(index.cardsPrinted("7/165").map(\.id)) == Set([tw.id, cn.id, en.id]))
        #expect(index.cardsPrinted("9/165").isEmpty)
    }

    /// The twin is in the other kind of Chinese with the same printed number, and only there.
    @Test func theTwinIsInTheOtherKindOfChinese() throws {
        let index = try index()
        #expect(index.chineseTwins(of: tw) == [cn])
        #expect(index.chineseTwins(of: cn) == [tw])
        #expect(index.chineseTwins(of: en).isEmpty)  // not Chinese
        #expect(index.chineseTwins(of: other).isEmpty)  // no card in the other kind with that number
    }
}

struct OlderCards {
    @Test func numberBottomRightBefore2017AndReprintsAreMarked() throws {
        var marked = entry("o-1", refs: ["o-1"])
        marked.reprinted = true
        let set = CardSet(id: "o", name: "Old", releaseDate: "2016-11-02", language: "en", official: 25,
                          cards: [marked, entry("o-2", refs: ["o-2"])])
        #expect(set.cards.map(set.card).map(\.numberOnRight) == [true, true])
        #expect(set.cards.map(set.card).map(\.reprinted) == [true, false])
        #expect(!String(decoding: try CardSet(id: "o", name: "O", releaseDate: "", language: "en", official: 0,
                                              cards: [entry("o-2", refs: [])]).encoded(), as: UTF8.self).contains("reprinted"))
        let letters = Card(id: "en/x", name: "x", number: "TG01", setID: "s", setName: "s", official: 30, pictured: false, printed: "TG1/TG30")
        #expect(letters.displayNumber == "#TG01")
    }
}

struct NumbersOnAsianCards {
    @Test(arguments: [
        ("001", "SV2a", 165, "2023-06-16", "ja", "1/165"), ("045", "SV-P", 0, "2022-11-29", "zh-tw", "45/SV-P"),
        ("010", "SV9", 0, "2025-01-24", "ja", nil), ("001", "neo1", 96, "2000-02-04", "ja", nil), ("A1", "X", 10, "2020-01-01", "ja", nil),
        ("001", "sv01", 198, "2023-03-31", "en", nil), ("004", "SM7a", 50, "2018-08-03", "ja", "4/60"),
        // Gem Packs print no set size: a four-digit number is the card's own, a longer one says nothing.
        ("0101", "CBB1C", 0, "2025-01-17", "zh-cn", "101"), ("2607", "CBB5C", 7, "2026-04-24", "zh-cn", "2607/7"),
        ("01013", "CBB1C", 0, "2025-01-17", "zh-cn", nil),
    ])
    func whatIsPrinted(number: String, set: String, official: Int, released: String, language: String, printed: String?) {
        #expect(AsianNumber.printed(number: number, setID: set, official: official, releaseDate: released, language: language) == printed)
    }

    @Test func bottomLeftSinceTheEndOf2016() {
        #expect(!AsianNumber.isOnRight(releaseDate: "2016-12-09", language: "ja"))
        #expect(AsianNumber.isOnRight(releaseDate: "2016-12-09", language: "en"))
        #expect(AsianNumber.isOnRight(releaseDate: "2015-07-18", language: "ja"))
    }
}
