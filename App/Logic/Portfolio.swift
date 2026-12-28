import CardScanner
import Foundation
import KortopiaKit
import Observation

/// The owner's cards. Every change goes to the database first: what is shown is what is saved.
@Observable
final class Portfolio {
    enum Problem: Equatable { case newerVersion, damaged, unreadable }

    /// A copy added by scanning.
    struct Addition: Equatable {
        /// The scanned card it was added from.
        let scan: UUID
        let cardID: String
        var version: String
    }

    struct Totals: Equatable {
        var value = 0.0
        var cards = 0
        /// Copies without a price in euro.
        var unpriced = 0
    }

    private(set) var entries: [PortfolioEntry] = []
    /// The copies added by scanning since the app was opened that are still in the portfolio, oldest first. Only in memory.
    private(set) var additions: [Addition] = []
    /// Why there is no portfolio. The file is left as it is.
    private(set) var problem: Problem?
    /// The latest change was not saved.
    var saveFailed = false
    let prices: PriceBook
    @ObservationIgnored private var database: PortfolioDatabase?
    /// Entries that are now part of another one, which already had the version they were changed to.
    @ObservationIgnored private var merged: [UUID: UUID] = [:]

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

    /// False if the card was not saved. `scan`: the scanned card it is added from, so that it can be undone there.
    @discardableResult
    func add(_ card: Card, version: String, scan: UUID? = nil) -> Bool {
        guard save({ try $0.add(SavedCard(card), version: version) }) != nil else { return false }
        if let scan { additions.append(Addition(scan: scan, cardID: card.id, version: version)) }
        prices.load([card.id])
        return true
    }

    /// Takes away one copy that was added from this scan. False, and nothing changed, if there is none or it was not saved.
    @discardableResult
    func undo(scan: UUID, version: String) -> Bool {
        guard let index = additions.lastIndex(where: { $0.scan == scan && $0.version == version }),
              let entry = entry(additions[index].cardID, version),
              save({ try $0.setQuantity(entry.quantity - 1, of: entry) }) != nil else { return false }
        additions.remove(at: index)
        return true
    }

    /// 0 removes the entry. Fewer copies take the newest additions with them: those from before are the ones that stay.
    @discardableResult
    func setQuantity(_ quantity: Int, of entry: PortfolioEntry) -> Bool {
        let current = self.entry(entry.id)
        guard save({ try $0.setQuantity(quantity, of: entry) }) != nil else { return false }
        if let current { forget(current.quantity - max(quantity, 0), of: current) }
        return true
    }

    /// The entry that now holds the cards: another one, if there already was one of that version.
    func changeVersion(of entry: PortfolioEntry, to version: String) -> PortfolioEntry? {
        let current = self.entry(entry.id)
        guard let changed = save({ try $0.changeVersion(entry, to: version) }) else { return nil }
        if changed.id != entry.id { merged[entry.id] = changed.id }
        if let current {
            for index in additions.indices where additions[index].cardID == current.card.id && additions[index].version == current.version {
                additions[index].version = version
            }
        }
        return changed
    }

    @discardableResult
    func remove(_ entry: PortfolioEntry) -> Bool {
        let current = self.entry(entry.id)
        guard save({ try $0.remove(entry) }) != nil else { return false }
        if let current { forget(.max, of: current) }
        return true
    }

    /// The newest `count` additions of an entry are no longer in the portfolio.
    private func forget(_ count: Int, of entry: PortfolioEntry) {
        var left = count
        for index in additions.indices.reversed() where left > 0 {
            if additions[index].cardID == entry.card.id, additions[index].version == entry.version {
                additions.remove(at: index)
                left -= 1
            }
        }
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

    /// The entry that holds the cards of this one now, for a screen that stays open while its version is changed elsewhere.
    func current(_ id: UUID) -> PortfolioEntry? {
        var id = id
        while let next = merged[id] { id = next }
        return entry(id)
    }

    private func entry(_ cardID: String, _ version: String) -> PortfolioEntry? {
        entries.first { $0.card.id == cardID && $0.version == version }
    }

    /// How many of each version of a card are owned.
    func owned(_ cardID: String) -> [String: Int] {
        entries.reduce(into: [:]) { owned, entry in
            if entry.card.id == cardID { owned[entry.version, default: 0] += entry.quantity }
        }
    }

    /// How many copies of each version were added from a scan and are still there.
    func added(from scan: UUID) -> [String: Int] {
        additions.reduce(into: [:]) { added, addition in
            if addition.scan == scan { added[addition.version, default: 0] += 1 }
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
