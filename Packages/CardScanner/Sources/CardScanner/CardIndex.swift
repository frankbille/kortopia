import Accelerate
import Foundation
import Synchronization

/// Every card with the fingerprints of its reference images, compared by brute force.
///
/// The fingerprints stay in half precision, as in the files, which are mapped rather than read: they cost little memory,
/// and are converted a few rows at a time while searching.
public final class CardIndex: Sendable {
    public let cards: [Card]
    /// The sets the cards were loaded from, in the order of the cards. Empty when the index wasn't loaded from files.
    public let sets: [CardSetInfo]
    /// Cards without artwork, by printed number. Only numbers that no other card prints.
    public let numberOnly: [String: Card]
    /// Every printed set size, to tell "other set" from "misread".
    public let setSizes: Set<Int>
    /// Length of one fingerprint.
    package let dim: Int
    private let rowCard: [Int]
    /// Pieces of the `.prints` files, few enough rows to convert at a time.
    private let pieces: [(data: Data, first: Int, rows: Int, row: Int)]
    private let byID: [String: Int]
    /// Names without punctuation and case, to compare.
    private let names: [String]
    /// The same for who drew them.
    private let illustrators: [String?]
    /// Cards that print the same number and have the same name: reprints.
    private let namesakes: [String: [Int]]
    private let shared = Mutex<[Int: [Card]]>([:])

    /// Artwork this alike may be the same artwork, so that only the number says which card it is. Less is needed of two
    /// cards with the same name, which are the likely reprints, and less still of two that are known to be printed again.
    /// Neither goes for two cards known to be drawn by different people.
    static let sameArtwork: Float = 0.90, sameArtworkAndName: Float = 0.80, sameReprint: Float = 0.65
    private static let pieceRows = 256

    /// - Parameter prints: the content of the `.prints` files, their rows in the order of the cards' `refs`.
    private init(cards: [Card], prints: [(data: Data, rows: Int)], dim: Int, sets: [CardSet] = []) throws {
        self.cards = cards
        var end = 0
        self.sets = sets.map { set in
            let start = end
            end += set.cards.count
            return CardSetInfo(language: set.language, setID: set.id, name: set.name, releaseDate: set.releaseDate,
                               official: set.official, cards: cards[start..<end])
        }
        self.dim = dim
        rowCard = cards.enumerated().flatMap { i, c in c.refs.map { _ in i } }
        var pieces: [(Data, Int, Int, Int)] = [], row = 0
        for p in prints {
            for first in stride(from: 0, to: p.rows, by: Self.pieceRows) {
                let rows = min(Self.pieceRows, p.rows - first)
                pieces.append((p.data, first, rows, row))
                row += rows
            }
        }
        self.pieces = pieces
        guard rowCard.count == row else { throw CardDataError(file: "index", reason: "\(rowCard.count) reference images but \(row) rows") }
        byID = Dictionary(cards.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard byID.count == cards.count else {
            var seen: Set<String> = []
            let twice = cards.first { !seen.insert($0.id).inserted }!.id
            throw CardDataError(file: "index", reason: "card id \(twice) appears twice")
        }
        var times: [String: Int] = [:]
        for n in cards.compactMap(\.printed) { times[n, default: 0] += 1 }
        numberOnly = Dictionary(uniqueKeysWithValues: cards.compactMap { c in
            c.refs.isEmpty ? c.printed.flatMap { times[$0] == 1 ? ($0, c) : nil } : nil
        })
        let names = cards.map { $0.name.lowercased().filter { $0.isLetter || $0.isNumber } }
        self.names = names
        illustrators = cards.map { $0.illustrator.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } } }
        namesakes = Dictionary(grouping: cards.indices.filter { cards[$0].printed != nil }) { "\(cards[$0].printed!) \(names[$0])" }
            .filter { $0.value.count > 1 }
        setSizes = Set(cards.compactMap { $0.printed?.split(separator: "/").last.flatMap { Int($0) } })
    }

    /// `values` holds `2 * dim` floats per reference image: artwork, then whole card.
    package convenience init(cards: [Card], values: [Float], dim: Int) throws {
        guard values.count % (dim * 2) == 0 else { throw CardDataError(file: "index", reason: "\(values.count) values") }
        try self.init(cards: cards, prints: [(Prints.encode(values, dim: dim), values.count / (dim * 2))], dim: dim)
    }

    /// Loads every set of every language: `<directory>/<language>/<setID>.json` and `.prints`.
    public convenience init(directory: URL) throws {
        var cards: [Card] = [], prints: [(data: Data, rows: Int)] = [], dim = 0
        let sets = try Self.sets(in: directory)
        for set in sets {
            let file = "\(set.language)/\(set.id).prints"
            let url = directory.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw CardDataError(file: file, reason: "missing") }
            let found = try Prints.header(data, file: file)
            guard found.rows == set.rows else { throw CardDataError(file: file, reason: "\(found.rows) rows, but the set lists \(set.rows) images") }
            if dim > 0, found.dim != dim { throw CardDataError(file: file, reason: "dimension \(found.dim), others have \(dim)") }
            dim = found.dim
            cards += set.cards.map(set.card)
            prints.append((data, found.rows))
        }
        guard dim > 0 else { throw CardDataError(file: directory.path, reason: "no card data") }
        try self.init(cards: cards, prints: prints, dim: dim, sets: sets)
    }

    /// The set files, oldest first within each language. Other files are ignored. They are read side by side.
    /// - Parameter current: refuse sets built with other crop regions or another Vision revision.
    package static func sets(in directory: URL, current: Bool = true) throws -> [CardSet] {
        let files = FileManager.default
        var found: [(language: String, name: String)] = []
        for language in try files.contentsOfDirectory(atPath: directory.path).sorted() {
            let folder = directory.appendingPathComponent(language)
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            let names = try files.contentsOfDirectory(atPath: folder.path)
            for name in names where name.hasSuffix(".prints") && !names.contains(String(name.dropLast(6)) + "json") {
                throw CardDataError(file: "\(language)/\(name)", reason: "has no .json file")
            }
            found += names.sorted().filter { $0.hasSuffix(".json") }.map { (language, $0) }
        }
        let read = Mutex<[Int: Result<CardSet, CardDataError>]>([:]), names = found
        DispatchQueue.concurrentPerform(iterations: found.count) { i in
            let (language, name) = names[i], file = "\(language)/\(name)"
            let result = Result { () throws(CardDataError) -> CardSet in
                let set: CardSet
                do {
                    set = try JSONDecoder().decode(CardSet.self, from: Data(contentsOf: directory.appendingPathComponent(file)))
                } catch {
                    throw CardDataError(file: file, reason: "cannot be read: \(error)")
                }
                guard set.language == language, "\(set.id).json" == name else { throw CardDataError(file: file, reason: "is set \(set.language)/\(set.id)") }
                guard !current || (set.geometry == CardGeometry.version && set.visionRevision == CardGeometry.visionRevision) else {
                    throw CardDataError(file: file, reason: "built for other crop regions or another Vision revision; rebuild the index")
                }
                return set
            }
            read.withLock { $0[i] = result }
        }
        let sets = try read.withLock { read in try found.indices.map { try read[$0]!.get() } }
        return sets.sorted { ($0.language, $0.releaseDate, $0.id) < ($1.language, $1.releaseDate, $1.id) }
    }

    public func card(id: String) -> Card? { byID[id].map { cards[$0] } }

    /// Cosine similarities of `query` (artwork then whole card, `2 * dim` long) with every reference image, summed.
    private func scores(_ query: [Float]) -> [Float] {
        let width = dim * 2, workers = min(8, pieces.count)
        return [Float](unsafeUninitializedCapacity: rowCard.count) { output, count in
            count = rowCard.count
            guard let base = output.baseAddress else { return }
            nonisolated(unsafe) let scores = base
            DispatchQueue.concurrentPerform(iterations: workers) { w in
                var floats = [Float](repeating: 0, count: Self.pieceRows * width)
                floats.withUnsafeMutableBufferPointer { floats in
                    for i in stride(from: w, to: pieces.count, by: workers) {
                        let p = pieces[i]
                        Prints.floats(p.data, from: p.first * width, count: p.rows * width, into: floats.baseAddress!)
                        vDSP_mmul(floats.baseAddress!, 1, query, 1, scores + p.row, 1, vDSP_Length(p.rows), 1, vDSP_Length(width))
                    }
                }
            }
        }
    }

    /// Best similarity per card (mean of art and full-card cosine similarity), best first.
    package func search(art: [Float], full: [Float], limit: Int = 25) -> [Candidate] {
        precondition(art.count == dim && full.count == dim)
        var best = [Float](repeating: -1, count: cards.count)
        for (r, score) in scores(art + full).enumerated() { best[rowCard[r]] = max(best[rowCard[r]], score / 2) }
        // The `limit` best, without sorting every card. Ties keep the order of the index.
        var top: [(card: Int, similarity: Float)] = []
        for (card, similarity) in best.enumerated() where top.count < limit || similarity > top[top.count - 1].similarity {
            var at = top.count
            while at > 0, top[at - 1].similarity < similarity { at -= 1 }
            top.insert((card, similarity), at: at)
            if top.count > limit { top.removeLast() }
        }
        return top.map { Candidate(card: cards[$0.card], similarity: $0.similarity) }
    }

    /// The other cards that could be taken for this one: the same artwork, or the same name and number. Slow the first time
    /// for a card, then remembered.
    package func sharingArtwork(_ card: Card) -> [Card] {
        guard let index = byID[card.id] else { return [] }
        if let known = shared.withLock({ $0[index] }) { return known }
        var found: [Int: Float] = [:]
        for other in cards[index].printed.flatMap({ namesakes["\($0) \(names[index])"] }) ?? [] where other != index {
            found[other] = 2  // ahead of any similarity
        }
        for row in rowCard.indices where rowCard[row] == index {
            guard let p = pieces.first(where: { $0.row <= row && row < $0.row + $0.rows }) else { continue }
            var query = [Float](repeating: 0, count: dim * 2)  // zeros for the whole card: only the artwork counts
            query.withUnsafeMutableBufferPointer {
                Prints.floats(p.data, from: (p.first + row - p.row) * dim * 2, count: dim, into: $0.baseAddress!)
            }
            for (r, score) in scores(query).enumerated() where score >= Self.sameReprint && rowCard[r] != index {
                let other = rowCard[r], sameName = names[other] == names[index]
                let drawnByTwo = illustrators[index].flatMap { a in illustrators[other].map { $0 != a } } ?? false
                let needed = !sameName || drawnByTwo ? Self.sameArtwork
                    : cards[index].reprinted && cards[other].reprinted ? Self.sameReprint : Self.sameArtworkAndName
                if score >= needed { found[other] = max(found[other] ?? 0, score) }
            }
        }
        let result = found.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { cards[$0.key] }
        shared.withLock { $0[index] = result }
        return result
    }

    /// All fingerprints as floats, for tests and timing.
    package var values: [Float] {
        pieces.flatMap { p in
            [Float](unsafeUninitializedCapacity: p.rows * dim * 2) { buffer, count in
                count = p.rows * dim * 2
                Prints.floats(p.data, from: p.first * dim * 2, count: count, into: buffer.baseAddress!)
            }
        }
    }
}
