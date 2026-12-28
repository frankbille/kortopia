import Foundation
import KortopiaKit

extension Portfolio {
    enum Sort: String, CaseIterable { case newest, name, value, set }

    typealias Order = SortOrder<Sort>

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
        case .name: list = CardSorting.byName(found, descending: order.reversed) { $0.card.name }
        case .value: list = CardSorting.byValue(found, lowestFirst: order.reversed, amount: amount(of:))
        }
        let copies = Self.copies(list)
        return [Group(id: "", setName: nil, entries: list, shown: copies, total: copies)]
    }

    /// One group for each set with a card in `found`, by name; the cards of a set by number.
    private func sets(_ found: [PortfolioEntry], reversed: Bool) -> [Group] {
        // Names saved at different times can differ: the newest one counts.
        var names: [String: String] = [:], totals: [String: Int] = [:]
        for entry in entries {
            let id = entry.card.setKey
            if names[id] == nil { names[id] = entry.card.setName }
            totals[id, default: 0] += entry.quantity
        }
        let groups = Dictionary(grouping: found, by: \.card.setKey).map { id, cards in
            let sorted = CardSorting.byNumber(cards, descending: false) { $0.card.number }
            return Group(id: id, setName: names[id]!, entries: sorted, shown: Self.copies(cards), total: totals[id]!)
        }.sorted {
            let result = $0.setName!.localizedStandardCompare($1.setName!)
            return result == .orderedSame ? $0.id < $1.id : result == .orderedAscending
        }
        return reversed ? groups.reversed() : groups
    }

    private static func copies(_ entries: [PortfolioEntry]) -> Int { entries.reduce(0) { $0 + $1.quantity } }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
