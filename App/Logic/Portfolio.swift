import CardScanner
import Foundation
import KortopiaKit
import Observation

/// The owner's cards. Every change goes to the database first: what is shown is what is saved.
@Observable
final class Portfolio {
    enum Problem: Equatable { case newerVersion, damaged, unreadable }
    enum Sort: String, CaseIterable { case newest, name, value, set }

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
        let saved = SavedCard(id: card.id, name: card.name, number: card.displayNumber, setID: card.setID,
                              setName: card.setName, image: card.image, versions: card.versions)
        guard save({ try $0.add(saved, version: version) }) != nil else { return nil }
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

    var totals: Totals {
        entries.reduce(into: Totals()) { totals, entry in
            totals.cards += entry.quantity
            if let value = value(of: entry) { totals.value += value } else { totals.unpriced += entry.quantity }
        }
    }

    func list(sortedBy sort: Sort, matching search: String = "") -> [PortfolioEntry] {
        let words = Self.fold(search).split(separator: " ")
        let found = words.isEmpty ? entries : entries.filter { entry in
            let text = Self.fold("\(entry.card.name) \(entry.card.number) \(entry.card.setName)")
            return words.allSatisfy { text.contains($0) }
        }
        func before(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        // `entries` is newest first, and sorting keeps that order among equals.
        switch sort {
        case .newest: return found
        case .name: return found.sorted { before($0.card.name, $1.card.name) }
        case .value: return found.sorted { (value(of: $0) ?? -1) > (value(of: $1) ?? -1) }
        case .set: return found.sorted {
            $0.card.setName == $1.card.setName ? before($0.card.number, $1.card.number) : before($0.card.setName, $1.card.setName)
        }
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: Prices

    /// Reads the stored prices at once, then fetches those that are older than `age`.
    func refreshPrices(olderThan age: TimeInterval = PriceBook.portfolioAge) async {
        await prices.refresh(entries.map(\.card.id), olderThan: age)
    }
}
