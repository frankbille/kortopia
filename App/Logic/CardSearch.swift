import Foundation
import KortopiaKit
import Observation

/// What a search looks in, of one card: the portfolio's search and the one among all cards go by the same rule. Folded, and as bytes, so that
/// tens of thousands of cards are looked through while the user types.
nonisolated struct SearchText: Sendable {
    /// Name, number and set.
    private let text: [UInt8]
    /// A card in another language is also found by it and by the set's code, from the start of a word.
    private let label: [[UInt8]]

    init(_ card: SavedCard) {
        text = Array(Self.fold("\(card.name) \(card.number) \(card.setName)").utf8)
        label = card.isEnglish ? [] : Self.words(card.setLabel)
    }

    static func words(_ search: String) -> [[UInt8]] { fold(search).split(separator: " ").map { Array($0.utf8) } }

    func has(_ word: [UInt8]) -> Bool {
        let found = text.withUnsafeBytes { text in
            word.withUnsafeBytes { memmem(text.baseAddress, text.count, $0.baseAddress, $0.count) != nil }
        }
        return found || label.contains { $0.starts(with: word) }
    }

    /// The text begins with the card's name.
    func begins(with word: [UInt8]) -> Bool { text.starts(with: word) }

    private static func fold(_ text: String) -> String {
        // Half and full width alike: "ﾋﾟ" is "ピ". Composed again at the end: bytes are compared.
        text.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
    }
}

/// Finds among all cards. What it needs is made once, so that each search is only looking.
nonisolated struct CardFinder: Sendable {
    private struct Entry: Sendable {
        let card: SavedCard
        let text: SearchText
        /// The number without "#" and leading zeros, all of it and what is before the "/".
        let number, head: String
        let language: String
    }

    /// By name, set and number.
    private let entries: [Entry]

    init(_ cards: [SavedCard]) {
        entries = cards.sorted { a, b in
            for (a, b) in [(a.name, b.name), (a.setName, b.setName), (a.number, b.number)] where a != b {
                let order = a.localizedStandardCompare(b)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return a.id < b.id
        }.map { card in
            let number = Self.plain(card.number)
            return Entry(card: card, text: SearchText(card), number: number, head: String(number.prefix { $0 != "/" }), language: card.language)
        }
    }

    /// The cards that have every word of the text, at most `limit`. First those with a word that is their number, then those in the language,
    /// then those whose name begins with the first word, and else by name, set and number.
    func find(_ text: String, first language: String, limit: Int = 100) -> [SavedCard] {
        let words = SearchText.words(text)
        guard let start = words.first else { return [] }
        // Those of them that can be a number, without leading zeros.
        let numbers = words.map { word in
            let text = String(decoding: word, as: UTF8.self)
            return text.contains(where: \.isNumber) ? Self.plain(text) : nil
        }
        // One list for each rank, the best first.
        var ranks = [[SavedCard]](repeating: [], count: 8)
        for entry in entries {
            var exact = false
            let matches = words.indices.allSatisfy { index in
                if let number = numbers[index] {
                    if entry.number == number || entry.head == number {
                        exact = true
                        return true
                    }
                    // "12/9" on the way to "12/98", whatever zeros the card's number has.
                    if number.contains("/"), entry.number.hasPrefix(number) { return true }
                }
                return entry.text.has(words[index])
            }
            guard matches else { continue }
            let rank = (exact ? 0 : 4) + (entry.language == language ? 0 : 2) + (entry.text.begins(with: start) ? 0 : 1)
            if ranks[rank].count < limit { ranks[rank].append(entry.card) }
        }
        return Array(ranks.joined().prefix(limit))
    }

    /// "012/098" and "#044" as "12/98" and "44".
    private static func plain(_ number: String) -> String {
        var plain = "", zero = false
        for character in number.lowercased() where character != "#" {
            // A zero that begins a number is left out, unless it is all of it.
            if character == "0", plain.last?.isNumber != true {
                zero = true
                continue
            }
            if zero, !character.isNumber { plain.append("0") }
            zero = false
            plain.append(character)
        }
        if zero { plain.append("0") }
        return plain
    }
}

/// The search among all cards, for when the scanner was wrong.
@Observable
final class CardSearch {
    private(set) var cards: [SavedCard] = []
    /// The text that `cards` belong to.
    private(set) var searched = ""
    /// The cards are still being read.
    private(set) var loading = false

    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let language: String
    @ObservationIgnored private var finder: Task<CardFinder, Never>?
    @ObservationIgnored private var latest = 0
    @ObservationIgnored private var loaded = false

    /// - Parameter language: its cards come first.
    init(catalog: Catalog, language: String) {
        (self.catalog, self.language) = (catalog, language)
    }

    func search(_ text: String) async {
        latest += 1
        let turn = latest
        // Also without a text, so that they are ready when somebody has typed one.
        let finder = finder ?? Task.detached(priority: .userInitiated) { [catalog] in CardFinder(await catalog.allCards()) }
        self.finder = finder
        guard !text.allSatisfy(\.isWhitespace) else {
            (cards, searched, loading) = ([], text, false)
            return
        }
        loading = !loaded
        let ready = await finder.value
        loaded = true
        let found = await Task.detached(priority: .userInitiated) { [language] in ready.find(text, first: language) }.value
        // A newer text has been searched for since.
        guard turn == latest else { return }
        loading = false
        guard !Task.isCancelled else { return }
        (cards, searched) = (found, text)
    }
}
