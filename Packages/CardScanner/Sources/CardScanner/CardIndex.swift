import Accelerate
import Foundation
import Synchronization

/// Every card with the fingerprints of its pictures, compared by brute force.
///
/// The fingerprints stay in half precision, in files that are mapped rather than read: they cost little memory, and are converted a few rows at a
/// time while searching.
public final class CardIndex: Sendable {
    /// The cards of one language, and where their fingerprints are.
    public struct Language: Sendable {
        public let language: String
        public let cards: [Card]
        /// Rows of a card's artwork and then the whole card, `fingerprintLength` numbers in half precision each. Best mapped.
        let prints: [(data: Data, offset: Int, rows: Int)]
        /// The place in `cards` that each row belongs to. Negative: nobody's any more.
        let owners: [Int32]

        /// - Parameters:
        ///   - prints: only rows, back to back, at least as many as there are owners.
        ///   - owners: the place in `cards` that each row belongs to, or -1.
        public init(language: String, cards: [Card], prints: Data, owners: [Int32]) {
            self.init(language: language, cards: cards, prints: [(prints, 0, owners.count)], owners: owners)
        }

        init(language: String, cards: [Card], prints: [(data: Data, offset: Int, rows: Int)], owners: [Int32]) {
            (self.language, self.cards, self.prints, self.owners) = (language, cards, prints, owners)
        }
    }

    public let cards: [Card]
    public let languages: [String]
    /// Cards without artwork, by printed number. Only codes that no other card prints, and only in English: "123/198" can be a misread number of
    /// any set, and there would be no picture to catch it.
    public let numberOnly: [String: Card]
    /// Every printed set size, to tell "other set" from "misread".
    public let setSizes: Set<Int>
    /// Printed numbers without a line, as Gem Packs 1 to 3 file their cards: the digits after a line on such a card are no set size.
    public let barePrinted: Set<String>
    /// Length of one fingerprint.
    package let dim: Int
    /// The card of each row, or -1.
    private let rowCard: [Int32]
    /// Few enough rows to convert at a time.
    private let pieces: [(data: Data, offset: Int, rows: Int, row: Int)]
    /// The cards of each language, in `cards`.
    private let ranges: [Range<Int>]
    /// Made when it is first needed, which is not while the app opens.
    private let places = Mutex<[String: Int]?>(nil)
    private let shared = Mutex<[Int: [Card]]>([:])
    /// Cards by printed number, made the first time it is needed, not while the index loads.
    private let byPrinted = Mutex<[String: [Card]]?>(nil)
    /// The rows of each card, as ranges in `rowCard`, for computing one card's similarity without comparing all rows. Made on first use.
    private let cardRows = Mutex<[Range<Int>]?>(nil)

    /// Artwork this alike may be the same artwork, so that only the number says which card it is. Less is needed of two
    /// cards with the same name, which are the likely reprints, and less still of two that are known to be printed again.
    /// Neither goes for two cards known to be drawn by different people.
    static let sameArtwork: Float = 0.90, sameArtworkAndName: Float = 0.80, sameReprint: Float = 0.65
    private static let pieceRows = 256

    public convenience init(_ languages: [Language]) throws { try self.init(languages, dim: fingerprintLength) }

    package init(_ languages: [Language], dim: Int) throws {
        self.dim = dim
        self.languages = languages.map(\.language)
        var pieces: [(Data, Int, Int, Int)] = [], row = 0, start = 0, ranges: [Range<Int>] = []
        var rowCard: [Int32] = []
        rowCard.reserveCapacity(languages.reduce(0) { $0 + $1.owners.count })
        for part in languages {
            for p in part.prints {
                guard p.offset + p.rows * dim * 4 <= p.data.count else { throw CardDataError(file: part.language, reason: "fewer fingerprints than cards") }
                for first in stride(from: 0, to: p.rows, by: Self.pieceRows) {
                    let rows = min(Self.pieceRows, p.rows - first)
                    pieces.append((p.data, p.offset + first * dim * 4, rows, row))
                    row += rows
                }
            }
            rowCard += part.owners.map { $0 < 0 ? -1 : $0 + Int32(start) }
            ranges.append(start..<start + part.cards.count)
            start += part.cards.count
        }
        guard rowCard.count == row else { throw CardDataError(file: "index", reason: "\(rowCard.count) pictures but \(row) rows") }
        (self.pieces, self.rowCard, self.ranges) = (pieces, rowCard, ranges)
        let cards = languages.count == 1 ? languages[0].cards : Array(languages.map(\.cards).joined())
        self.cards = cards

        var codes: [String: Card] = [:], sizes: Set<Int> = [], bare: Set<String> = []
        for card in cards {
            guard let printed = card.printed else { continue }
            if let slash = printed.utf8.firstIndex(of: 47) {
                if let size = Int(printed[printed.utf8.index(after: slash)...]) { sizes.insert(size) }
            } else {
                bare.insert(printed)
                if !card.pictured, CardScript(language: card.language) == .latin { codes[printed] = card }
            }
        }
        setSizes = sizes
        barePrinted = bare
        if !codes.isEmpty {
            var times: [String: Int] = [:]
            for card in cards { if let printed = card.printed, codes[printed] != nil { times[printed, default: 0] += 1 } }
            codes = codes.filter { times[$0.key] == 1 }
        }
        numberOnly = codes
    }

    /// `values` holds `2 * dim` floats per row, one for each card that has a picture, in their order.
    package convenience init(cards: [Card], values: [Float], dim: Int) throws {
        guard values.count % (dim * 2) == 0 else { throw CardDataError(file: "index", reason: "\(values.count) values") }
        var parts: [Language] = [], start = 0
        var names: [String] = []
        for card in cards where !names.contains(card.language) { names.append(card.language) }
        for language in names {
            let own = cards.filter { $0.language == language }
            let owners = own.indices.filter { own[$0].pictured }.map(Int32.init)
            let end = min(start + owners.count * dim * 2, values.count)
            parts.append(Language(language: language, cards: own, prints: [(Prints.encode(Array(values[start..<end]), dim: dim), Prints.headerSize, (end - start) / dim / 2)], owners: owners))
            start = end
        }
        guard start == values.count else { throw CardDataError(file: "index", reason: "more rows than cards with a picture") }
        try self.init(parts, dim: dim)
    }

    public func card(id: String) -> Card? { place(id).map { cards[$0] } }

    private func place(_ id: String) -> Int? {
        places.withLock { places in
            if places == nil { places = Dictionary(cards.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }) }
            return places![id]
        }
    }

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
                        Prints.floats(p.data, at: p.offset, count: p.rows * width, into: floats.baseAddress!)
                        vDSP_mmul(floats.baseAddress!, 1, query, 1, scores + p.row, 1, vDSP_Length(p.rows), 1, vDSP_Length(width))
                    }
                }
            }
        }
    }

    /// For each language the best cards by similarity (mean of art and full-card cosine similarity), best first. So a language finds the same,
    /// however many others there are.
    package func search(art: [Float], full: [Float], limit: Int = 25) -> [[Candidate]] {
        precondition(art.count == dim && full.count == dim)
        var best = [Float](repeating: -1, count: cards.count)
        for (r, score) in scores(art + full).enumerated() where rowCard[r] >= 0 { best[Int(rowCard[r])] = max(best[Int(rowCard[r])], score / 2) }
        return ranges.map { range in
            // The `limit` best, without sorting every card. Ties keep the order of the index.
            var top: [(card: Int, similarity: Float)] = []
            for card in range {
                let similarity = best[card]
                guard top.count < limit || similarity > top[top.count - 1].similarity else { continue }
                var at = top.count
                while at > 0, top[at - 1].similarity < similarity { at -= 1 }
                top.insert((card, similarity), at: at)
                if top.count > limit { top.removeLast() }
            }
            return top.map { Candidate(card: cards[$0.card], similarity: $0.similarity) }
        }
    }

    /// The other cards that could be taken for this one, in any language: the same artwork, or the same name and number. Slow the first time
    /// for a card, then remembered.
    package func sharingArtwork(_ card: Card) -> [Card] {
        guard let index = place(card.id) else { return [] }
        if let known = shared.withLock({ $0[index] }) { return known }
        let name = Self.letters(card.name), illustrator = card.illustrator.map(Self.letters)
        var found: [Int: Float] = [:]
        if let printed = card.printed {
            for other in cards.indices where cards[other].printed == printed && other != index && Self.letters(cards[other].name) == name {
                found[other] = 2  // ahead of any similarity
            }
        }
        for row in rowCard.indices where rowCard[row] == Int32(index) {
            guard let p = pieces.first(where: { $0.row <= row && row < $0.row + $0.rows }) else { continue }
            var query = [Float](repeating: 0, count: dim * 2)  // zeros for the whole card: only the artwork counts
            query.withUnsafeMutableBufferPointer {
                Prints.floats(p.data, at: p.offset + (row - p.row) * dim * 4, count: dim, into: $0.baseAddress!)
            }
            for (r, score) in scores(query).enumerated() where score >= Self.sameReprint && rowCard[r] != Int32(index) && rowCard[r] >= 0 {
                let other = Int(rowCard[r]), it = cards[other], sameName = Self.letters(it.name) == name
                let drawnByTwo = illustrator.flatMap { a in it.illustrator.map { Self.letters($0) != a } } ?? false
                let needed = !sameName || drawnByTwo ? Self.sameArtwork
                    : card.reprinted && it.reprinted ? Self.sameReprint : Self.sameArtworkAndName
                if score >= needed { found[other] = max(found[other] ?? 0, score) }
            }
        }
        let result = found.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { cards[$0.key] }
        shared.withLock { $0[index] = result }
        return result
    }

    /// All cards with this printed number. There can be several, from unrelated sets with the same size.
    /// Made the first time it is needed, so that finding a card by its number doesn't go through all cards in every frame.
    package func cardsPrinted(_ printed: String) -> [Card] {
        byPrinted.withLock { lookup in
            if lookup == nil {
                var made: [String: [Card]] = [:]
                for card in cards { if let printed = card.printed { made[printed, default: []].append(card) } }
                lookup = made
            }
            return lookup![printed] ?? []
        }
    }

    /// All cards in the other kind of Chinese with the same printed number. Empty when the card isn't Chinese or prints no number.
    /// There can be several, from unrelated sets with the same size: the most alike one to the frame decides.
    package func chineseTwins(of card: Card) -> [Card] {
        let kind = CardScript(language: card.language)
        guard kind == .traditional || kind == .simplified, let printed = card.printed else { return [] }
        let otherKind: CardScript = kind == .traditional ? .simplified : .traditional
        return cardsPrinted(printed).filter { CardScript(language: $0.language) == otherKind }
    }

    /// The similarity of one card to the given fingerprints, as `search` computes it: the mean of artwork and whole-card cosine
    /// similarity, the best over the card's reference images. Nil when the card has no picture. Only the card's own rows are compared.
    package func similarity(of card: Card, art: [Float], full: [Float]) -> Float? {
        guard let index = place(card.id) else { return nil }
        let rows = cardRows.withLock { rows in
            if rows == nil {
                var made = Array(repeating: 0..<0, count: cards.count)
                for (r, owner) in rowCard.enumerated() where owner >= 0 {
                    let card = Int(owner)
                    if made[card].isEmpty { made[card] = r..<(r + 1) } else { made[card] = made[card].lowerBound..<(r + 1) }
                }
                rows = made
            }
            return rows![index]
        }
        guard !rows.isEmpty else { return nil }
        let query = art + full, width = dim * 2
        var best: Float = -1
        // Only the pieces that overlap the card's rows, and only those rows.
        for p in pieces where p.row < rows.upperBound && rows.lowerBound < p.row + p.rows {
            let first = max(rows.lowerBound, p.row), last = min(rows.upperBound, p.row + p.rows)
            let count = (last - first) * width
            var floats = [Float](repeating: 0, count: count)
            floats.withUnsafeMutableBufferPointer { buffer in
                Prints.floats(p.data, at: p.offset + (first - p.row) * dim * 4, count: count, into: buffer.baseAddress!)
            }
            for r in 0..<(last - first) {
                var score: Float = 0
                for k in 0..<width { score += floats[r * width + k] * query[k] }
                best = max(best, score / 2)
            }
        }
        return best >= 0 ? best : nil
    }

    /// A name without punctuation and case, to compare.
    private static func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// All fingerprints as floats, for tests and timing.
    package var values: [Float] {
        pieces.flatMap { p in
            [Float](unsafeUninitializedCapacity: p.rows * dim * 2) { buffer, count in
                count = p.rows * dim * 2
                Prints.floats(p.data, at: p.offset, count: count, into: buffer.baseAddress!)
            }
        }
    }
}
