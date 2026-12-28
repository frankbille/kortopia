import CardScanner
import Foundation
import KortopiaKit
import Observation

/// A set as the user has it: their cards from the portfolio, and the missing ones from the card list.
@Observable
final class SetModel: Hashable {
    enum Scope: String, CaseIterable { case owned, all }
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
    @ObservationIgnored private let portfolio: Portfolio
    @ObservationIgnored private let list: CardList
    /// What the cards were worth when they were last sorted by value: they don't move while prices come in.
    private var settled: [String: CardSorting.Amount] = [:]

    init(id: String, name: String, portfolio: Portfolio, list: CardList) {
        self.id = id
        self.name = name
        self.portfolio = portfolio
        self.list = list
        settle()
    }

    nonisolated static func == (a: SetModel, b: SetModel) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    var info: CardSetInfo? { list[id] }
    var listed: Bool { info != nil }
    var loading: Bool { list.loading }

    /// A day in UTC.
    var released: Date? { info.flatMap { try? Date($0.releaseDate, strategy: .iso8601.year().month().day()) } }

    private var entries: [PortfolioEntry] { portfolio.entries.filter { $0.card.setKey == id } }

    var ownedCount: Int { Set(entries.map(\.card.id)).count }

    /// Different cards in the set, and never fewer than we have. Nil: the card list doesn't have the set.
    var total: Int? {
        info.map { max(Set($0.cards.map(\.id)).union(entries.map(\.card.id)).count, $0.official) }
    }

    var totals: Portfolio.Totals { portfolio.totals(of: entries) }

    /// By number.
    private var cards: [Item] {
        var ours = Dictionary(grouping: entries, by: \.card.id)
        var items = (info?.cards ?? []).map { card in
            let entries = ours.removeValue(forKey: card.id) ?? []
            return Item(card: entries.first?.card ?? SavedCard(card), entries: entries)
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
        case .value: CardSorting.byValue(items, lowestFirst: order.reversed) { settled[$0.id] ?? CardSorting.Amount() }
        }
    }

    /// All our copies of all versions, or for a missing card one copy of its most common version: never another version's price.
    func amount(_ item: Item) -> CardSorting.Amount {
        guard item.owned else {
            let prices = portfolio.prices[item.id], version = item.card.versions.first ?? ""
            return CardSorting.Amount(eur: prices?.value(for: version), usd: prices?.usdValue(for: version))
        }
        let amounts = item.entries.map(portfolio.amount(of:))
        let euro = amounts.compactMap(\.eur), dollars = amounts.compactMap(\.usd)
        if !euro.isEmpty { return CardSorting.Amount(eur: euro.reduce(0, +)) }
        return CardSorting.Amount(usd: dollars.isEmpty ? nil : dollars.reduce(0, +))
    }

    /// Whether the price has been fetched, also when there turned out to be none.
    func isPriceKnown(_ item: Item) -> Bool { portfolio.prices[item.id] != nil }

    /// Sorting by value goes by the prices as they are now.
    func settle() {
        let items = cards
        portfolio.prices.load(items.map(\.id))
        settled = Dictionary(items.map { ($0.id, amount($0)) }) { a, _ in a }
    }

    /// Ours are refreshed with the rest of the portfolio.
    func refreshMissing(among cardIDs: [String]) async {
        let ours = Set(entries.map(\.card.id))
        await portfolio.prices.refresh(cardIDs.filter { !ours.contains($0) }, olderThan: PriceBook.portfolioAge)
    }

    /// Pull to refresh: our cards of the set and those on screen.
    func pull(visible: [String]) async {
        await portfolio.prices.refresh(entries.map(\.card.id) + visible, olderThan: PriceBook.pullAge)
        settle()
    }
}
