import Foundation
import KortopiaKit
import Observation

/// The prices in memory, shared by the scanner and the portfolio. They come from the phone at once, and again when a sync brought new ones.
@Observable
final class PriceBook {
    private var prices: [String: CardPrices] = [:]
    /// All prices have come once: a card without one has none.
    private(set) var complete = false
    /// The day the prices are from. Nil: none have come.
    private(set) var day: Day?
    @ObservationIgnored private var loaded: Set<String> = []
    @ObservationIgnored private let catalog: Catalog

    init(catalog: Catalog) { self.catalog = catalog }

    /// Without prices in it: the server has none. Nil: we don't know yet, as the prices haven't all come.
    subscript(cardID: String) -> CardPrices? { prices[cardID] }

    func load(_ cardIDs: [String]) {
        let new = cardIDs.filter { !loaded.contains($0) }
        guard !new.isEmpty else { return }
        put(new, catalog.prices(new), complete: catalog.isComplete(.prices))
    }

    /// The same in the background, for many cards.
    func prepare(_ cardIDs: [String]) async { await read(cardIDs.filter { !loaded.contains($0) }) }

    /// After a sync.
    func reload() async { await read(Array(loaded), all: true) }

    private func read(_ cards: [String], all: Bool = false) async {
        guard !cards.isEmpty else { return }
        let catalog = catalog
        let (found, complete) = await Task.detached(priority: .utility) { (await catalog.currentPrices(cards), catalog.isComplete(.prices)) }.value
        put(cards, found, complete: complete, all: all)
    }

    private func put(_ cardIDs: [String], _ found: [String: CardPrices], complete: Bool, all: Bool = false) {
        loaded.formUnion(cardIDs)
        if complete != self.complete { self.complete = complete }
        // A card that is read alone may have newer prices than the rest.
        if all || day == nil, let now = found.values.first?.day.flatMap({ Day($0) }), now != day { day = now }
        var prices = prices
        for id in cardIDs { prices[id] = found[id] ?? (complete ? CardPrices(cardID: id, prices: []) : nil) }
        if prices != self.prices { self.prices = prices }
    }
}
