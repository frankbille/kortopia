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
        #expect(index.dim == dim)
        #expect(zip(index.values, oldValues + newValues).allSatisfy { abs($0 - $1) < 0.001 })
    }

    @Test func knowsItsSets() throws {
        let index = try CardIndex(directory: try folder([(new, newValues), (old, oldValues)]))
        #expect(index.sets.map(\.id) == ["en/zz", "en/aa"])
        #expect(index.sets.map(\.name) == ["Old", "New"])
        #expect(index.sets.map(\.releaseDate) == ["2023-01-01", "2025-01-01"])
        #expect(index.sets.map(\.official) == [0, 198])
        #expect(index.sets.map { $0.cards.map(\.id) } == [["en/zz-1"], ["en/aa-1", "en/aa-2"]])
    }

    @Test func halfPrecisionKeepsValues() throws {
        let values = (0..<dim * 2 * 3).map { Float(sin(Double($0))) / 3 }
        let back = try Prints.decode(Prints.encode(values, dim: dim), file: "t")
        #expect(back.rows == 3 && back.dim == dim)
        #expect(zip(back.values, values).allSatisfy { abs($0 - $1) < 0.0005 })
        #expect(try Prints.decode(Prints.encode([], dim: dim), file: "t").rows == 0)
    }

    @Test(arguments: [
        "truncated", "not prints", "too few rows", "bad json", "no prints", "no json", "old geometry", "duplicate id", "wrong folder",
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
        case "duplicate id":
            var set = old
            set.cards = [entry("aa-1", refs: ["zz-1"])]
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

struct SearchOrder {
    @Test func bestFirstByMeanOfBothPrintsAndBestImage() throws {
        let cards = [card("a", refs: ["1", "2"]), card("b"), card("none", refs: [])]
        // a: a poor image and one that matches the artwork only; b: matches both halves.
        let values = unit(3) + unit(3) + unit(0) + unit(3) + unit(0, 1) + unit(0, 1)
        let found = try CardIndex(cards: cards, values: values, dim: dim).search(art: unit(0), full: unit(0))
        #expect(found.map(\.card.id) == ["en/b", "en/a", "en/none"])
        #expect(abs(found[0].similarity - 0.7071) < 0.001)
        #expect(found[1].similarity == 0.5)
    }

    @Test func tiesKeepTheOrderOfTheIndexAndLimitApplies() throws {
        let cards = (0..<40).map { card("\($0)") }
        let index = try CardIndex(cards: cards, values: cards.flatMap { _ in unit(0) + unit(0) }, dim: dim)
        #expect(index.search(art: unit(0), full: unit(0)).map(\.card) == Array(cards.prefix(25)))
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
            Card(id: "en/\(id)", name: name, number: id, setID: "s", setName: "S", official: 9, refs: [id], printed: printed)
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
            Card(id: "en/\(id)", name: "Magnemite", number: id, setID: "s", setName: "S", official: 9, refs: [id], printed: "\(id)/9",
                 reprinted: reprinted)
        }
        let cards = [copy("1", reprinted: true), copy("2", reprinted: true), copy("3", reprinted: false)]
        let like: [Float] = [0.7, (1 - 0.7 * 0.7 as Float).squareRoot(), 0, 0]
        let index = try CardIndex(cards: cards, values: unit(0) + unit(0) + like + unit(0) + like + unit(0), dim: dim)
        #expect(index.sharingArtwork(cards[0]) == [cards[1]])
    }

    @Test func cardsDrawnByTwoPeopleNeedMoreThanTheSameName() throws {
        func ivysaur(_ id: String, by illustrator: String?) -> Card {
            Card(id: "en/\(id)", name: "Ivysaur", number: id, setID: "s", setName: "S", official: 9, refs: [id], printed: "\(id)/9",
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
        #expect(index.search(art: unit(1), full: unit(1)).first?.card == cards[600])
        #expect(index.values.count == 700 * dim * 2)
    }
}

struct AmbiguousNumbers {
    @Test func aNumberThatTwoCardsPrintIsNeverEnough() throws {
        let cards = [card("a", printed: "SH1", refs: []), card("b", printed: "SH1", refs: []),
                     card("c", printed: "SH2", refs: []), card("d", printed: "SH2"), card("e", printed: "SH3", refs: [])]
        let index = try CardIndex(cards: cards, values: unit(0) + unit(0), dim: dim)
        #expect(index.numberOnly == ["SH3": cards[4]])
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
        let letters = Card(id: "en/x", name: "x", number: "TG01", setID: "s", setName: "s", official: 30, refs: [], printed: "TG1/TG30")
        #expect(letters.displayNumber == "#TG01")
    }
}
