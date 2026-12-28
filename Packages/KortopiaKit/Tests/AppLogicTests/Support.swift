import CardScanner
import Foundation
import KortopiaKit
@testable import AppLogic

struct NoPrices: PriceSource {
    func prices(for cardID: String) async throws -> [VersionPrice] { throw URLError(.notConnectedToInternet) }
}

struct FixedPrices: PriceSource {
    let prices: [String: VersionPrice]
    func prices(for cardID: String) async throws -> [VersionPrice] { prices[cardID].map { [$0] } ?? [] }
}

func card(_ ref: String = "sv01-001", name: String = "Pineco", set: String = "Scarlet & Violet",
          versions: [String] = ["normal", "reverse"], language: String = "en") -> Card {
    Card(id: "\(language)/\(ref)", name: name, number: String(ref.suffix(3)), setID: String(ref.prefix { $0 != "-" }), setName: set,
         official: 198, refs: [ref], printed: nil, versions: versions)
}

func portfolio(_ database: PortfolioDatabase? = nil) -> Portfolio {
    Portfolio(source: NoPrices()) { try database ?? .inMemory() }
}

/// A second has passed every time it is asked, so that no two taps are a double tap.
func stepping() -> () -> Date {
    var time = Date(timeIntervalSince1970: 0)
    return {
        time += 1
        return time
    }
}

extension Portfolio {
    /// The cards in the order they are shown, without the headers.
    func list(_ order: Order, matching search: String = "") -> [PortfolioEntry] { groups(order, matching: search).flatMap(\.entries) }
}
