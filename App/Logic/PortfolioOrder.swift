import Foundation
import KortopiaKit

extension Portfolio {
    enum Sort: String, CaseIterable { case newest, name, value, set }

    /// How the portfolio is sorted. Saved as text: the way of sorting, as before the order could be turned around, and "-reversed".
    struct Order: Equatable, RawRepresentable {
        /// Another way of sorting begins in its own start order.
        var sort: Sort { didSet { if sort != oldValue { reversed = false } } }
        /// Not the order this way of sorting starts in: newest first, from A, highest value first.
        var reversed: Bool

        init(_ sort: Sort, reversed: Bool = false) {
            self.sort = sort
            self.reversed = reversed
        }

        init?(rawValue: String) {
            let reversed = rawValue.hasSuffix(Self.turned)
            guard let sort = Sort(rawValue: String(rawValue.dropLast(reversed ? Self.turned.count : 0))) else { return nil }
            self.init(sort, reversed: reversed)
        }

        var rawValue: String { sort.rawValue + (reversed ? Self.turned : "") }

        private static let turned = "-reversed"
    }

    /// The cards under one header.
    struct Group: Identifiable, Equatable {
        /// Language and set id; "" when there are no headers.
        let id: String
        /// The set's name. Nil: these cards have no header.
        let setName: String?
        let entries: [PortfolioEntry]
        /// Copies in `entries`, and copies owned of the set in all: more than are shown while searching.
        let shown: Int, total: Int
    }

    /// The cards that match the search, in order. Equal cards are newest first, in both directions.
    func groups(_ order: Order, matching search: String = "") -> [Group] {
        let words = Self.fold(search).split(separator: " ")
        let found = words.isEmpty ? entries : entries.filter { entry in
            let text = Self.fold("\(entry.card.name) \(entry.card.number) \(entry.card.setName)")
            return words.allSatisfy { text.contains($0) }
        }
        if found.isEmpty { return [] }
        let list: [PortfolioEntry]
        switch order.sort {
        case .set: return sets(found, reversed: order.reversed)
        // `entries` is newest first.
        case .newest: list = order.reversed ? found.reversed() : found
        case .name: list = Self.sorted(found.map { ($0, $0.card.name) }, descending: order.reversed) { $0.localizedStandardCompare($1) }
        case .value: list = byValue(found, lowestFirst: order.reversed)
        }
        let copies = Self.copies(list)
        return [Group(id: "", setName: nil, entries: list, shown: copies, total: copies)]
    }

    /// Those with a price in euro, then those with only one in dollars, then those without. Dollars and euros are never compared.
    private func byValue(_ found: [PortfolioEntry], lowestFirst: Bool) -> [PortfolioEntry] {
        var euro: [(PortfolioEntry, Double)] = [], dollars: [(PortfolioEntry, Double)] = [], unpriced: [PortfolioEntry] = []
        for entry in found {
            if let value = value(of: entry) {
                euro.append((entry, value))
            } else if let usd = prices[entry.card.id]?.usdValue(for: entry.version) {
                dollars.append((entry, usd * Double(entry.quantity)))
            } else {
                unpriced.append(entry)
            }
        }
        return [euro, dollars].flatMap { Self.sorted($0, descending: !lowestFirst, Self.compare) } + unpriced
    }

    /// One group for each set with a card in `found`, by name; the cards of a set by number.
    private func sets(_ found: [PortfolioEntry], reversed: Bool) -> [Group] {
        // Two languages can have the same set id.
        func key(_ entry: PortfolioEntry) -> String { "\(entry.card.id.prefix { $0 != "/" })/\(entry.card.setID)" }
        // Names saved at different times can differ: the newest one counts.
        var names: [String: String] = [:], totals: [String: Int] = [:]
        for entry in entries {
            let id = key(entry)
            if names[id] == nil { names[id] = entry.card.setName }
            totals[id, default: 0] += entry.quantity
        }
        let groups = Dictionary(grouping: found, by: key).map { id, cards in
            let sorted = Self.sorted(cards.map { ($0, NumberKey($0.card.number)) }, descending: false, Self.compare)
            return Group(id: id, setName: names[id]!, entries: sorted, shown: Self.copies(cards), total: totals[id]!)
        }.sorted {
            let result = $0.setName!.localizedStandardCompare($1.setName!)
            return result == .orderedSame ? $0.id < $1.id : result == .orderedAscending
        }
        return reversed ? groups.reversed() : groups
    }

    /// Sorted by the keys, each made once. Equal keys keep their order, also when descending: Swift doesn't promise a stable sort.
    private static func sorted<Key>(_ keyed: [(PortfolioEntry, Key)], descending: Bool,
                                    _ compare: (Key, Key) -> ComparisonResult) -> [PortfolioEntry] {
        keyed.enumerated().sorted { a, b in
            let result = compare(a.element.1, b.element.1)
            return result == .orderedSame ? a.offset < b.offset : (result == .orderedAscending) != descending
        }.map(\.element.0)
    }

    private static func compare<Key: Comparable>(_ a: Key, _ b: Key) -> ComparisonResult {
        a < b ? .orderedAscending : b < a ? .orderedDescending : .orderedSame
    }

    private static func copies(_ entries: [PortfolioEntry]) -> Int { entries.reduce(0) { $0 + $1.quantity } }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// A card number such as "001/198", "60a/122", "TG1/TG30" or "#XY150a", for sorting: 2 < 10 < 60 < 60a < 61 < SH2 < SH10 < TG1.
private struct NumberKey: Comparable {
    let letterFirst: Int, letters: String
    /// The number without leading zeros, as text so that it can be of any length; its length is -1 without one.
    let length: Int, digits: String
    let rest: String

    init(_ number: String) {
        var text = number.lowercased()[...]
        if text.hasPrefix("#") { text = text.dropFirst() }
        text = text.prefix { $0 != "/" }
        func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }
        letterFirst = text.first.map(isDigit) == true ? 0 : 1
        let letters = text.prefix { $0.isLetter }
        text = text.dropFirst(letters.count)
        let number = text.prefix(while: isDigit)
        let digits = number.drop { $0 == "0" }
        self.letters = String(letters)
        self.digits = String(digits)
        length = number.isEmpty ? -1 : digits.count
        rest = String(text.dropFirst(number.count))
    }

    static func < (a: NumberKey, b: NumberKey) -> Bool {
        (a.letterFirst, a.letters, a.length, a.digits, a.rest) < (b.letterFirst, b.letters, b.length, b.digits, b.rest)
    }
}
