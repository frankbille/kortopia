import Foundation
import KortopiaKit
import Observation

/// A set as the user has it: their cards from the portfolio, and the missing ones from the card list.
@Observable
final class SetModel: Hashable {
    enum Scope: String, CaseIterable { case owned, all }
    /// What the set screen counts: one of each card, or all its versions.
    enum Count: String, CaseIterable { case cards, master }
    enum Sort: String, CaseIterable { case number, name, value }
    typealias Order = SortOrder<Sort>

    /// One card of the set, whatever the number of versions and copies.
    struct Item: Identifiable, Equatable {
        /// As saved with the newest of our entries, else as in the card list.
        let card: SavedCard
        /// Ours, one for each version. Empty: we don't have the card.
        let entries: [PortfolioEntry]
        var id: String { card.id }
        var quantity: Int { entries.reduce(0) { $0 + $1.quantity } }
        var owned: Bool { !entries.isEmpty }
    }

    /// Language and set id, such as "en/sv01".
    let id: String
    /// As in the portfolio's header.
    let name: String
    var language: String { CardLabel.language(of: id) }
    @ObservationIgnored private let portfolio: Portfolio
    @ObservationIgnored private let list: CardList
    /// What the cards were worth when they were last sorted by value: they don't move while prices come in.
    private var settled: [String: Double] = [:]

    init(id: String, name: String, portfolio: Portfolio, list: CardList) {
        self.id = id
        self.name = name
        self.portfolio = portfolio
        self.list = list
        settle()
    }

    nonisolated static func == (a: SetModel, b: SetModel) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    var info: CatalogSet? { list[id] }
    var listed: Bool { info != nil }
    var loading: Bool { list.loading }

    /// A day in UTC.
    var released: Date? { PriceText.day(info?.releaseDate) }

    private var entries: [PortfolioEntry] { portfolio.entries.filter { $0.card.setKey == id } }

    var ownedCount: Int { Set(entries.map(\.card.id)).count }

    /// Different cards in the set, and never fewer than we have. Nil: the card list doesn't have the set.
    var total: Int? {
        info.map { max(Set($0.cards.map(\.id)).union(entries.map(\.card.id)).count, $0.official) }
    }

    /// Nil: it can't be counted for this set.
    var master: MasterSet? { list.master(id) }

    /// How many of the master set's versions we have.
    func owned(of master: MasterSet) -> Int { master.owned(portfolio.entries(of:)) }

    /// How far we are with one card, as it is now.
    func progress(of cardID: String) -> MasterSet.Progress? {
        master?.progress(of: cardID, versions: portfolio.entries(of: cardID).map(\.version))
    }

    var totals: Portfolio.Totals { portfolio.totals(of: entries) }

    /// By number.
    private var cards: [Item] {
        var ours = Dictionary(grouping: entries, by: \.card.id)
        var items = (info?.cards ?? []).map { card in
            let entries = ours.removeValue(forKey: card.id) ?? []
            return Item(card: entries.first?.card ?? card, entries: entries)
        }
        // Ours that the card list doesn't have.
        items += ours.sorted { $0.key < $1.key }.map { Item(card: $0.value[0].card, entries: $0.value) }
        return CardSorting.byNumber(items, descending: false) { $0.card.number }
    }

    /// Equal cards are by number in both directions. `reversed` by value is lowest first.
    func items(_ scope: Scope, _ order: Order) -> [Item] {
        let items = scope == .all ? cards : cards.filter(\.owned)
        return switch order.sort {
        case .number: CardSorting.byNumber(items, descending: order.reversed) { $0.card.number }
        case .name: CardSorting.byName(items, descending: order.reversed) { $0.card.name }
        case .value: CardSorting.byValue(items, lowestFirst: order.reversed) { settled[$0.id] }
        }
    }

    /// Of all our copies of all versions, or for a missing card of one copy of its most common version: never another version's price.
    func worth(_ item: Item) -> Portfolio.Worth? {
        guard item.owned else {
            let price = portfolio.prices[item.id]?.price(for: item.card.versions.first ?? "")
            return price?.cents.map { Portfolio.Worth(cents: Double($0), calculated: false) }
        }
        let worths = item.entries.compactMap(portfolio.worth(of:))
        return worths.first.map { worths.dropFirst().reduce($0, +) }
    }

    /// Whether the price has come, also when there turned out to be none.
    func isPriceKnown(_ item: Item) -> Bool { portfolio.prices[item.id] != nil }

    /// Sorting by value goes by the prices as they are now.
    func settle() {
        let items = cards
        portfolio.prices.load(items.map(\.id))
        settled = items.reduce(into: [:]) { $0[$1.id] = worth($1)?.euro }
    }
}
