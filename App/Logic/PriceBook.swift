import Foundation
import KortopiaKit
import Observation

/// The prices in memory, shared by the scanner and the portfolio. Stored ones show at once; newer ones replace them.
@Observable
final class PriceBook {
    static let scanAge: TimeInterval = 3600, portfolioAge: TimeInterval = 24 * 3600, pullAge: TimeInterval = 5 * 60

    private(set) var prices: [String: CardPrices] = [:]
    @ObservationIgnored private let store: PriceStore

    init(store: PriceStore) { self.store = store }

    subscript(cardID: String) -> CardPrices? { prices[cardID] }

    func load(_ cardIDs: [String]) {
        prices.merge(store.stored(cardIDs)) { $1 }
    }

    func refresh(_ cardIDs: [String], olderThan age: TimeInterval) async {
        load(cardIDs)
        await store.refresh(cardIDs, olderThan: age) { [weak self] fetched in
            await self?.put(fetched)
        }
    }

    private func put(_ fetched: CardPrices) { prices[fetched.cardID] = fetched }
}
