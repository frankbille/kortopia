import CardScanner
import Foundation
import KortopiaKit
@testable import AppLogic

func card(_ ref: String = "sv01-001", name: String = "Pineco", set: String = "Scarlet & Violet",
          versions: [String] = ["normal", "reverse"], language: String = "en") -> Card {
    Card(id: "\(language)/\(ref)", name: name, number: String(ref.suffix(3)), setID: String(ref.prefix { $0 != "-" }), setName: set,
         official: 198, refs: [ref], printed: nil, versions: versions)
}

func portfolio(_ database: PortfolioDatabase? = nil, catalog: Catalog = .inMemory()) -> Portfolio {
    Portfolio(catalog: catalog) { try database ?? .inMemory() }
}

/// A catalog that has all the prices there are.
func catalog(prices: [String: [VersionPrice]]) throws -> Catalog {
    let catalog = Catalog.inMemory()
    for (id, prices) in prices { try catalog.store(CardPrices(cardID: id, prices: prices)) }
    try catalog.markComplete()
    return catalog
}

func euro(_ eur: Double?, low: Double? = nil, _ version: String = "normal") -> VersionPrice {
    VersionPrice(version: version, eur: eur, eurLow: low)
}

/// The currencies that the texts are tested in, at rates that make the sums easy to follow.
let krone = ShownCurrency(code: "DKK", perEuro: 7.47)

func inEuro(_ locale: String) -> PriceText { PriceText(currency: .euro, locale: Locale(identifier: locale)) }

func inKroner(_ locale: String) -> PriceText { PriceText(currency: krone, locale: Locale(identifier: locale)) }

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
