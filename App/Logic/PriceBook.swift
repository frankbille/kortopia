import Foundation
import KortopiaKit
import Observation

/// The prices in memory, shared by the scanner and the portfolio. They come from the phone at once, and again when a sync brought new ones.
@Observable
final class PriceBook {
    private var prices: [String: CardPrices] = [:]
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

    /// After a sync. Read in the background, because it can be thousands.
    func reload() async {
        let cards = Array(loaded), catalog = catalog
        let (found, complete) = await Task.detached(priority: .utility) { (await catalog.currentPrices(cards), catalog.isComplete(.prices)) }.value
        put(cards, found, complete: complete)
    }

    private func put(_ cardIDs: [String], _ found: [String: CardPrices], complete: Bool) {
        loaded.formUnion(cardIDs)
        var prices = prices
        for id in cardIDs { prices[id] = found[id] ?? (complete ? CardPrices(cardID: id, prices: []) : nil) }
        if prices != self.prices { self.prices = prices }
    }
}
