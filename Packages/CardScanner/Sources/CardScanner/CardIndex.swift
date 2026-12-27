import Accelerate
import Foundation

/// Every card with the fingerprints of its reference images, compared by brute force.
public final class CardIndex: Sendable {
    public let cards: [Card]
    /// Cards without artwork, by printed number.
    public let numberOnly: [String: Card]
    /// Every printed set size, to tell "other set" from "misread".
    public let setSizes: Set<Int>
    /// Length of one fingerprint.
    package let dim: Int
    private let rowCard: [Int]
    /// `2 * dim` floats per reference image: artwork, then whole card.
    package let values: [Float]
    private let byID: [String: Int]

    package init(cards: [Card], values: [Float], dim: Int) throws {
        self.cards = cards
        self.values = values
        self.dim = dim
        rowCard = cards.enumerated().flatMap { i, c in c.refs.map { _ in i } }
        guard rowCard.count * dim * 2 == values.count else {
            throw CardDataError(file: "index", reason: "\(rowCard.count) reference images but \(values.count) values")
        }
        byID = Dictionary(cards.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard byID.count == cards.count else {
            var seen: Set<String> = []
            let twice = cards.first { !seen.insert($0.id).inserted }!.id
            throw CardDataError(file: "index", reason: "card id \(twice) appears twice")
        }
        numberOnly = Dictionary(cards.compactMap { c in c.refs.isEmpty ? c.printed.map { ($0, c) } : nil }, uniquingKeysWith: { a, _ in a })
        setSizes = Set(cards.compactMap { $0.printed?.split(separator: "/").last.flatMap { Int($0) } })
    }

    /// Loads every set of every language: `<directory>/<language>/<setID>.json` and `.prints`.
    public convenience init(directory: URL) throws {
        var sets: [(set: CardSet, prints: (rows: Int, dim: Int, values: [Float]))] = []
        for set in try Self.sets(in: directory) {
            let file = "\(set.language)/\(set.id).prints"
            let url = directory.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw CardDataError(file: file, reason: "missing") }
            let prints = try Prints.decode(data, file: file)
            guard prints.rows == set.rows else { throw CardDataError(file: file, reason: "\(prints.rows) rows, but the set lists \(set.rows) images") }
            if let first = sets.first, first.prints.dim != prints.dim {
                throw CardDataError(file: file, reason: "dimension \(prints.dim), others have \(first.prints.dim)")
            }
            sets.append((set, prints))
        }
        guard let dim = sets.first?.prints.dim else { throw CardDataError(file: directory.path, reason: "no card data") }
        var values: [Float] = []
        values.reserveCapacity(sets.reduce(0) { $0 + $1.prints.values.count })
        for s in sets { values += s.prints.values }
        try self.init(cards: sets.flatMap { s in s.set.cards.map(s.set.card) }, values: values, dim: dim)
    }

    /// The set files, oldest first within each language. Other files are ignored.
    /// - Parameter current: refuse sets built with other crop regions or another Vision revision.
    package static func sets(in directory: URL, current: Bool = true) throws -> [CardSet] {
        let files = FileManager.default
        var sets: [CardSet] = []
        for language in try files.contentsOfDirectory(atPath: directory.path).sorted() {
            let folder = directory.appendingPathComponent(language)
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            let names = try files.contentsOfDirectory(atPath: folder.path)
            for name in names where name.hasSuffix(".prints") && !names.contains(String(name.dropLast(6)) + "json") {
                throw CardDataError(file: "\(language)/\(name)", reason: "has no .json file")
            }
            for name in names.sorted() where name.hasSuffix(".json") {
                let file = "\(language)/\(name)", set: CardSet
                do {
                    set = try JSONDecoder().decode(CardSet.self, from: Data(contentsOf: folder.appendingPathComponent(name)))
                } catch {
                    throw CardDataError(file: file, reason: "cannot be read: \(error)")
                }
                guard set.language == language, "\(set.id).json" == name else { throw CardDataError(file: file, reason: "is set \(set.language)/\(set.id)") }
                guard !current || (set.geometry == CardGeometry.version && set.visionRevision == CardGeometry.visionRevision) else {
                    throw CardDataError(file: file, reason: "built for other crop regions or another Vision revision; rebuild the index")
                }
                sets.append(set)
            }
        }
        return sets.sorted { ($0.language, $0.releaseDate, $0.id) < ($1.language, $1.releaseDate, $1.id) }
    }

    public func card(id: String) -> Card? { byID[id].map { cards[$0] } }

    /// Best similarity per card (mean of art and full-card cosine similarity), best first.
    package func search(art: [Float], full: [Float], limit: Int = 25) -> [Candidate] {
        precondition(art.count == dim && full.count == dim)
        let rows = rowCard.count
        var best = [Float](repeating: -1, count: cards.count)
        if rows > 0 {
            let query = art + full
            var scores = [Float](repeating: 0, count: rows)
            vDSP_mmul(values, 1, query, 1, &scores, 1, vDSP_Length(rows), 1, vDSP_Length(dim * 2))
            for r in 0..<rows { best[rowCard[r]] = max(best[rowCard[r]], scores[r] / 2) }
        }
        return best.enumerated().sorted { ($1.element, $0.offset) < ($0.element, $1.offset) }.prefix(limit)
            .map { Candidate(card: cards[$0.offset], similarity: $0.element) }
    }
}
