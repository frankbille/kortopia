import Foundation
import KortopiaKit

/// Copies of a card that are the same in everything, which the card's page shows as one line. Only a way to show them: what is done is done to
/// certain copies, by their ids.
struct CopyLine: Identifiable, Equatable {
    let cardID, version, condition: String
    /// Newest first. Never empty.
    let copies: [PortfolioCopy]
    /// The oldest copy: a line stays the same one while copies are added to it or taken from it, and when all of it is changed.
    var id: String { copies.last!.id }
    var count: Int { copies.count }
    var shown: [ShownCopy] { copies.map { ShownCopy(id: $0.id, cardID: cardID, version: version, condition: condition) } }
}

extension Portfolio {
    /// What a number of lines are worth together.
    struct CopiesTotal: Equatable {
        /// Nil: none of them has a price.
        var worth: Worth?
        /// Copies without a price.
        var unpriced: Int
    }

    /// Every copy of the card: the version `first` first, then in the order of `order`, and within a version best condition first.
    /// - Parameter order: `versions(of:)`, for a caller that has it.
    func lines(of cardID: String, first: String? = nil, order: [String]? = nil) -> [CopyLine] {
        let ours = entries.filter { $0.card.id == cardID }
        guard let card = ours.first?.card else { return [] }
        let order = order ?? versions(of: card)
        let held = Dictionary(uniqueKeysWithValues: ours.map { ($0.version, $0.copies) })
        // A version that has come since `order` was worked out is last.
        return Self.unique((first.map { [$0] } ?? []) + order + ours.map(\.version)).flatMap { version -> [CopyLine] in
            guard let copies = held[version] else { return [] }
            let alike = Dictionary(grouping: copies, by: \.condition)
            return CardCondition.counts(copies).map { CopyLine(cardID: cardID, version: version, condition: $0.code, copies: alike[$0.code]!) }
        }
    }

    /// What a copy of the card can be, the card list's versions first. Unknown ("") only when a copy of ours is.
    /// - Parameter listed: those of the card list, for a caller that has them.
    func versions(of card: SavedCard, listed: [String]? = nil) -> [String] {
        let ours = entries.filter { $0.card.id == card.id }
        let known = (listed ?? catalog.card(card.id)?.versions ?? []) + card.versions + ours.flatMap(\.card.versions)
        return Self.unique(known.filter { !$0.isEmpty } + ours.map(\.version))
    }

    /// Nil without a price for the line's version.
    func part(_ line: CopyLine) -> WorthPart? {
        guard let price = prices[line.cardID]?.price(for: line.version), let full = price.cents,
              let each = worth(of: line.cardID, version: line.version, condition: line.condition)?.cents else { return nil }
        return WorthPart(code: line.condition, count: line.count, price: full, each: each,
                         share: each == full ? nil : shares.share(of: price, condition: line.condition))
    }

    func total(of lines: [CopyLine]) -> CopiesTotal {
        var cents = 0, calculated = false, priced = false, unpriced = 0
        for line in lines {
            guard let part = part(line) else {
                unpriced += line.count
                continue
            }
            priced = true
            cents += part.cents
            if part.share != nil { calculated = true }
        }
        return CopiesTotal(worth: priced ? Worth(cents: cents, calculated: calculated) : nil, unpriced: unpriced)
    }

    static func unique(_ versions: [String]) -> [String] {
        var seen = Set<String>()
        return versions.filter { seen.insert($0).inserted }
    }
}

enum CopyText {
    /// "4 Normal, 1 Master Ball": how many of each version of one card, in the card's order.
    static func versions(_ entries: [PortfolioEntry]) -> String {
        let order = entries.first?.card.versions ?? [], names = VersionName.names(Portfolio.unique(order + entries.map(\.version)))
        func place(_ version: String) -> (Int, String) { (order.firstIndex(of: version) ?? order.count, version) }
        return entries.sorted { place($0.version) < place($1.version) }.map { entry in
            let name = names[entry.version] ?? VersionName.name(entry.version)
            return name.isEmpty ? "\(entry.quantity)" : "\(entry.quantity) \(name)"
        }.joined(separator: ", ")
    }
}
