import Foundation

/// How a list of cards is sorted. Saved as text: the way of sorting, as before the order could be turned around, and "-reversed".
struct SortOrder<Sort: RawRepresentable & Equatable>: Equatable, RawRepresentable where Sort.RawValue == String {
    /// Another way of sorting begins in its own start order.
    var sort: Sort { didSet { if sort != oldValue { reversed = false } } }
    /// Not the order this way of sorting starts in: newest first, lowest number first, from A, highest value first.
    var reversed: Bool

    init(_ sort: Sort, reversed: Bool = false) {
        self.sort = sort
        self.reversed = reversed
    }

    init?(rawValue: String) {
        let turned = "-reversed", reversed = rawValue.hasSuffix(turned)
        guard let sort = Sort(rawValue: String(rawValue.dropLast(reversed ? turned.count : 0))) else { return nil }
        self.init(sort, reversed: reversed)
    }

    var rawValue: String { sort.rawValue + (reversed ? "-reversed" : "") }
}

/// The sorting that the portfolio and the set screen share. Equal items keep the order they came in, in both directions.
enum CardSorting {
    /// What something is worth in euro and in dollars, where there is a price.
    struct Amount: Equatable {
        var eur: Double?
        var usd: Double?
    }

    static func byName<T>(_ items: [T], descending: Bool, name: (T) -> String) -> [T] {
        sorted(items.map { ($0, name($0)) }, descending: descending) { $0.localizedStandardCompare($1) }
    }

    static func byNumber<T>(_ items: [T], descending: Bool, number: (T) -> String) -> [T] {
        sorted(items.map { ($0, NumberKey(number($0))) }, descending: descending, compare)
    }

    /// Those with a price in euro, then those with only one in dollars, then those without. Dollars and euros are never compared.
    static func byValue<T>(_ items: [T], lowestFirst: Bool, amount: (T) -> Amount) -> [T] {
        var euro: [(T, Double)] = [], dollars: [(T, Double)] = [], unpriced: [T] = []
        for item in items {
            let amount = amount(item)
            if let value = amount.eur {
                euro.append((item, value))
            } else if let usd = amount.usd {
                dollars.append((item, usd))
            } else {
                unpriced.append(item)
            }
        }
        return [euro, dollars].flatMap { sorted($0, descending: !lowestFirst, compare) } + unpriced
    }

    /// Sorted by the keys, each made once. Equal keys keep their order, also when descending: Swift doesn't promise a stable sort.
    private static func sorted<T, Key>(_ keyed: [(T, Key)], descending: Bool, _ compare: (Key, Key) -> ComparisonResult) -> [T] {
        keyed.enumerated().sorted { a, b in
            let result = compare(a.element.1, b.element.1)
            return result == .orderedSame ? a.offset < b.offset : (result == .orderedAscending) != descending
        }.map(\.element.0)
    }

    private static func compare<Key: Comparable>(_ a: Key, _ b: Key) -> ComparisonResult {
        a < b ? .orderedAscending : b < a ? .orderedDescending : .orderedSame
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
