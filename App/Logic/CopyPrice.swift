import Foundation
import KortopiaKit

/// What one copy of a card is worth, and why. **This is the only place that decides it**: the portfolio, the card's page, the sides of a trade
/// and every total ask `Portfolio.price(of:)`, so that they can't say different things.
///
/// 1. A graded copy is worth what cards with its very company and grade sell for, when the phone has that price.
/// 2. Else it is worth the usual price, which is that of a card that isn't graded, and the app says so. Never the price of another grade or company.
/// 3. Any other copy is worth the part of the usual price that its condition gives.
struct CopyPrice: Equatable {
    enum Basis: Equatable {
        /// The usual price as it is.
        case usual
        /// A part of the usual price, in percent.
        case condition(Int)
        /// The price for its company and grade: who says so, and the day it is from.
        case grade(source: String, day: Day)
        /// It is graded, and there is no price for that.
        case asUngraded
    }

    /// The price it is worked out from, in cents in euro. Not always whole: a price in another currency is converted with the rate, and is then shown
    /// in that currency as it came.
    let price: Double
    /// What the copy is worth, in cents in euro.
    let cents: Double
    let basis: Basis

    /// The share of the price, in percent. Nil: it is worth the price as it is.
    var share: Int? { if case .condition(let share) = basis { share } else { nil } }
    var worth: Portfolio.Worth {
        var source: String?
        if case .grade(let name, _) = basis { source = name }
        return Portfolio.Worth(cents: cents, calculated: share != nil, asUngraded: basis == .asUngraded, sources: source.map { [$0] } ?? [])
    }
}

extension Portfolio {
    /// What one or more copies are worth.
    struct Worth: Equatable {
        /// In euro. See `CopyPrice.price`.
        var cents: Double
        /// Not the price as it is: at least one copy is worth another amount, because of its condition.
        var calculated: Bool
        /// At least one copy is graded and counts as one that isn't.
        var asUngraded = false
        /// Who the prices for a grade among them come from. Empty: there are none.
        var sources: Set<String> = []
        var euro: Double { cents / 100 }

        static func + (a: Worth, b: Worth) -> Worth {
            Worth(cents: a.cents + b.cents, calculated: a.calculated || b.calculated, asUngraded: a.asUngraded || b.asUngraded,
                  sources: b.sources.isEmpty ? a.sources : a.sources.union(b.sources))
        }

        static func * (a: Worth, count: Int) -> Worth {
            var all = a
            all.cents *= Double(count)
            return all
        }
    }

    /// The copies of a line, which are in one condition or graded alike.
    struct WorthPart: Equatable {
        let count: Int
        let copy: CopyPrice
        var cents: Double { copy.cents * Double(count) }
        var share: Int? { copy.share }
        var worth: Worth { copy.worth * count }
    }

    struct Totals: Equatable {
        /// In euro.
        var value = 0.0
        var cards = 0
        /// Copies without a price.
        var unpriced = 0
        /// As `Worth.sources`.
        var sources: Set<String> = []
    }

    /// What one copy is worth. Nil without a price.
    func price(of cardID: String, version: String, condition: String, grading: Grading?) -> CopyPrice? {
        price(prices[cardID]?.price(for: version), cardID, version, condition, grading)
    }

    /// - Parameter usual: looked up already, as it is the same for every copy of an entry.
    private func price(_ usual: VersionPrice?, _ cardID: String, _ version: String, _ condition: String, _ grading: Grading?) -> CopyPrice? {
        // Without a rate for its currency, nothing can be said in euro. The usual price is then still right about what it says it is.
        if let grading, let own = gradedPrices[cardID, version, grading], let perEuro = own.currency == "EUR" ? 1 : rates()?.perEuro(own.currency) {
            let cents = Double(own.amount) / perEuro
            return CopyPrice(price: cents, cents: cents, basis: .grade(source: own.source, day: own.day))
        }
        guard let usual, let full = usual.cents else { return nil }
        if grading != nil { return CopyPrice(price: Double(full), cents: Double(full), basis: .asUngraded) }
        // Most have no condition, and nothing is looked up for them.
        guard !condition.isEmpty, let share = shares.share(of: usual, condition: condition, graded: false),
              let cents = shares.cents(of: usual, condition: condition, graded: false), cents != full
        else { return CopyPrice(price: Double(full), cents: Double(full), basis: .usual) }
        return CopyPrice(price: Double(full), cents: Double(cents), basis: .condition(share))
    }

    /// What some of an entry's copies are worth, and how many of them have no price.
    private func worth(of entry: PortfolioEntry, _ copies: some Sequence<PortfolioCopy>) -> (worth: Worth?, unpriced: Int) {
        let usual = prices[entry.card.id]?.price(for: entry.version)
        var worth: Worth?, unpriced = 0
        for copy in copies {
            guard let one = price(usual, entry.card.id, entry.version, copy.condition, copy.grading)?.worth else {
                unpriced += 1
                continue
            }
            worth = worth.map { $0 + one } ?? one
        }
        return (worth, unpriced)
    }

    /// What all copies of an entry that have a price are worth, each in its own condition or graded. Nil when none has.
    func worth(of entry: PortfolioEntry) -> Worth? { worth(of: entry, entry.copies).worth }

    /// `worth(of:)` in euro, to sort by.
    func value(of entry: PortfolioEntry) -> Double? { worth(of: entry)?.euro }

    var totals: Totals { totals(of: entries) }

    func totals(of entries: [PortfolioEntry]) -> Totals {
        var totals = Totals(), cents = 0.0
        for entry in entries {
            totals.cards += entry.quantity
            let (worth, unpriced) = worth(of: entry, entry.copies)
            totals.unpriced += unpriced
            guard let worth else { continue }
            cents += worth.cents
            if !worth.sources.isEmpty { totals.sources.formUnion(worth.sources) }
        }
        totals.value = cents / 100
        return totals
    }

    /// What the copies added after a day are worth, in cents.
    func worth(addedAfter day: Day) -> Int {
        // Newest first.
        Int(entries.reduce(0.0) { $0 + (worth(of: $1, $1.copies.prefix { Day($0.addedAt) > day }).worth?.cents ?? 0) }.rounded())
    }

    /// Nil without a price for the line's copies.
    func part(_ line: CopyLine) -> WorthPart? {
        price(of: line.cardID, version: line.version, condition: line.condition, grading: line.grading).map { WorthPart(count: line.count, copy: $0) }
    }

    func total(of lines: [CopyLine]) -> CopiesTotal {
        lines.reduce(into: CopiesTotal(worth: nil, unpriced: 0)) { total, line in
            guard let part = part(line) else { return total.unpriced += line.count }
            total.worth = total.worth.map { $0 + part.worth } ?? part.worth
        }
    }
}

/// Who has to be named where their prices are shown, and how. It follows from the source that the server names, so that a price from another never
/// gets this name.
struct PriceCredit: Equatable, Identifiable {
    /// As they ask for it, and so the same in every language.
    let text: String
    let page: URL
    var id: String { text }

    /// By the server's name for the source. See "Prices for graded cards" in `docs/ARCHITECTURE.md`.
    private static let known = ["pokeinvest": PriceCredit(text: "Prices by PokeInvest", page: URL(string: "https://www.pokeinvest.io")!)]

    static func of(_ sources: Set<String>) -> [PriceCredit] { sources.sorted().compactMap { known[$0] } }
}
