import CardScanner
import Foundation
import KortopiaKit
import Observation

/// The owner's cards. Every change goes to the database first: what is shown is what is saved.
@Observable
final class Portfolio {
    enum Problem: Equatable { case newerVersion, damaged, unreadable }

    struct Addition: Equatable {
        let cardID: String
        let version: String
    }

    struct Totals: Equatable {
        var value = 0.0
        var cards = 0
        /// Copies without a price in euro.
        var unpriced = 0
    }

    private(set) var entries: [PortfolioEntry] = []
    /// Why there is no portfolio. The file is left as it is.
    private(set) var problem: Problem?
    /// The latest change was not saved.
    var saveFailed = false
    let prices: PriceBook
    @ObservationIgnored private var database: PortfolioDatabase?

    init(source: any PriceSource = TCGdexPriceSource(), open: () throws -> PortfolioDatabase) {
        var database: PortfolioDatabase?
        do {
            let opened = try open()
            entries = try opened.entries()
            database = opened
        } catch PortfolioError.newerVersion {
            problem = .newerVersion
        } catch PortfolioError.damaged {
            problem = .damaged
        } catch {
            problem = .unreadable
        }
        self.database = database
        // The scanner shows prices also without a portfolio; they are then only kept in memory.
        prices = PriceBook(store: PriceStore(database: database ?? (try! .inMemory()), source: source))
    }

    var available: Bool { database != nil }

    // MARK: Changes

    /// Nil if the card was not saved.
    func add(_ card: Card, version: String) -> Addition? {
        guard save({ try $0.add(SavedCard(card), version: version) }) != nil else { return nil }
        prices.load([card.id])
        return Addition(cardID: card.id, version: version)
    }

    /// Takes away one copy again.
    @discardableResult
    func undoAdd(_ addition: Addition) -> Bool {
        guard let entry = entry(addition.cardID, addition.version) else { return false }
        return setQuantity(entry.quantity - 1, of: entry)
    }

    /// 0 removes the entry.
    @discardableResult
    func setQuantity(_ quantity: Int, of entry: PortfolioEntry) -> Bool {
        save { try $0.setQuantity(quantity, of: entry) } != nil
    }

    /// The entry that now holds the cards: another one, if there already was one of that version.
    func changeVersion(of entry: PortfolioEntry, to version: String) -> PortfolioEntry? {
        save { try $0.changeVersion(entry, to: version) }
    }

    @discardableResult
    func remove(_ entry: PortfolioEntry) -> Bool {
        save { try $0.remove(entry) } != nil
    }

    private func save<T>(_ change: (PortfolioDatabase) throws -> T) -> T? {
        guard let database else {
            saveFailed = true
            return nil
        }
        do {
            let result = try change(database)
            entries = try database.entries()
            return result
        } catch {
            saveFailed = true
            return nil
        }
    }

    // MARK: Reading

    func entry(_ id: UUID) -> PortfolioEntry? { entries.first { $0.id == id } }

    private func entry(_ cardID: String, _ version: String) -> PortfolioEntry? {
        entries.first { $0.card.id == cardID && $0.version == version }
    }

    /// How many of each version of a card are owned.
    func owned(_ cardID: String) -> [String: Int] {
        entries.reduce(into: [:]) { owned, entry in
            if entry.card.id == cardID { owned[entry.version, default: 0] += entry.quantity }
        }
    }

    /// Value in euro of all copies of an entry, nil without a price in euro.
    func value(of entry: PortfolioEntry) -> Double? {
        prices[entry.card.id]?.value(for: entry.version).map { $0 * Double(entry.quantity) }
    }

    /// Of all copies of an entry, in euro and in dollars, for sorting and showing.
    func amount(of entry: PortfolioEntry) -> CardSorting.Amount {
        CardSorting.Amount(eur: value(of: entry),
                           usd: prices[entry.card.id]?.usdValue(for: entry.version).map { $0 * Double(entry.quantity) })
    }

    var totals: Totals { totals(of: entries) }

    func totals(of entries: [PortfolioEntry]) -> Totals {
        entries.reduce(into: Totals()) { totals, entry in
            totals.cards += entry.quantity
            if let value = value(of: entry) { totals.value += value } else { totals.unpriced += entry.quantity }
        }
    }

    // MARK: Prices

    /// Reads the stored prices at once, then fetches those that are older than `age`.
    func refreshPrices(olderThan age: TimeInterval = PriceBook.portfolioAge) async {
        await prices.refresh(entries.map(\.card.id), olderThan: age)
    }
}

extension SavedCard {
    /// A card of the scanner's list, as the portfolio saves it.
    init(_ card: Card) {
        self.init(id: card.id, name: card.name, number: card.displayNumber, setID: card.setID,
                  setName: card.setName, image: card.image, versions: card.versions)
    }

    /// Language and set id: two languages can have the same set id.
    var setKey: String { "\(id.prefix { $0 != "/" })/\(setID)" }
}
