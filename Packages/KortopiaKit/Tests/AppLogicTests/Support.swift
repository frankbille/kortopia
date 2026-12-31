import CardScanner
import Foundation
import KortopiaKit
@testable import AppLogic

func card(_ ref: String = "sv01-001", name: String = "Pineco", set: String = "Scarlet & Violet",
          versions: [String] = ["normal", "reverse"], language: String = "en") -> Card {
    Card(id: "\(language)/\(ref)", name: name, number: String(ref.suffix(3)), setID: String(ref.prefix { $0 != "-" }), setName: set,
         official: 198, printed: nil, versions: versions)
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

/// Short ways to do to an entry what the card's page does to lines, for tests that are about something else.
extension Portfolio {
    /// The copy as it is now, as a line of its own.
    private func line(of copy: PortfolioCopy) -> CopyLine? {
        for entry in entries {
            if let now = entry.copies.first(where: { $0.id == copy.id }) {
                return CopyLine(cardID: entry.card.id, version: entry.version, condition: now.grading == nil ? now.condition : "", grading: now.grading,
                                copies: [now])
            }
        }
        return nil
    }

    /// 0 removes the entry. Fewer copies take the newest there are now.
    @discardableResult
    func setQuantity(_ quantity: Int, of entry: PortfolioEntry) -> Bool {
        let more = max(quantity, 0) - entry.quantity
        if quantity <= 0 { return remove(entry) }
        if more > 0 { return (0..<more).allSatisfy { _ in add(entry.card, version: entry.version) } }
        let copies = self.entry(entry.id)?.copies ?? []
        return change(copies.prefix(-more).compactMap(line(of:)), .remove) == .done
    }

    /// The entry that now holds the cards.
    @discardableResult
    func changeVersion(of entry: PortfolioEntry, to version: String) -> PortfolioEntry? {
        guard version != entry.version else { return self.entry(entry.id) }
        for copy in entry.copies {
            guard let line = line(of: copy), change(line, .all, .version(version)) == .done else { return nil }
        }
        return self.entry(.init(cardID: entry.card.id, version: version))
    }

    /// "" removes it.
    @discardableResult
    func setCondition(_ condition: String, of copies: [PortfolioCopy], in entry: PortfolioEntry) -> Bool {
        copies.allSatisfy { copy in line(of: copy).map { change($0, .all, .condition(condition)) == .done } ?? false }
    }

    /// Takes away the newest of the copies in this condition.
    @discardableResult
    func removeOne(of entry: PortfolioEntry, condition: String) -> Bool {
        guard let line = lines(of: entry.card.id).first(where: { $0.version == entry.version && $0.condition == condition }) else { return false }
        return change(line, .one, .remove) == .done
    }
}
