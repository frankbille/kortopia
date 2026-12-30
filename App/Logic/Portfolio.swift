import CardScanner
import Foundation
import KortopiaKit
import Observation

/// What came of finishing a trade.
enum TradeResult {
    case done(FinishedTrade)
    /// A copy isn't as it was shown. Nothing was changed, and what is saved is shown now.
    case changed
    /// It was not saved.
    case failed
}

/// The owner's cards. Every change goes to the database first: what is shown is what is saved.
@Observable
final class Portfolio {
    enum Problem: Equatable { case newerVersion, damaged, unreadable }

    /// A copy added by scanning.
    struct Addition: Equatable {
        /// The scanned card it was added from.
        let scan: UUID
        let copy: String
        let cardID: String
        var version: String
    }

    /// What one or more copies are worth.
    struct Worth: Equatable {
        var cents: Int
        /// Not the price as it is: at least one copy is worth another amount, because of its condition.
        var calculated: Bool
        var euro: Double { Double(cents) / 100 }
    }

    /// The copies of an entry that are in one condition.
    struct WorthPart: Equatable {
        let code: String
        let count: Int
        /// The price of one copy as it is, and what one in this condition is worth, in cents.
        let price: Int, each: Int
        /// The share of the price, in percent. Nil: they are worth the price as it is.
        let share: Int?
        var cents: Int { each * count }
        var worth: Worth { Worth(cents: cents, calculated: share != nil) }
    }

    struct Totals: Equatable {
        var value = 0.0
        var cards = 0
        /// Copies without a price.
        var unpriced = 0
    }

    private(set) var entries: [PortfolioEntry] = []
    /// What a copy in each condition is worth of the usual price.
    private(set) var shares = ConditionShares()
    /// The copies added by scanning since the app was opened that are still in the portfolio, oldest first. Only in memory.
    private(set) var additions: [Addition] = []
    /// Why there is no portfolio. The file is left as it is.
    private(set) var problem: Problem?
    /// The whole portfolio has come from the server once. Before that, an empty one says nothing.
    private(set) var complete = false
    /// The latest change was not saved.
    var saveFailed = false
    let prices: PriceBook
    /// Called after every change that was made here.
    @ObservationIgnored var changed: () -> Void = {}
    /// Called when `entries` have changed, here or by a sync.
    @ObservationIgnored var shown: () -> Void = {}
    @ObservationIgnored let database: PortfolioDatabase?
    @ObservationIgnored private let catalog: Catalog
    /// What entries became when their version was changed.
    @ObservationIgnored private var moved: [PortfolioEntry.ID: PortfolioEntry.ID] = [:]
    /// Rises with every change made here.
    @ObservationIgnored private var changes = 0
    /// The additions as they were before the last trade, for when it is undone.
    @ObservationIgnored private var additionsBeforeTrade: [Addition] = []

    init(catalog: Catalog, open: () throws -> PortfolioDatabase) {
        var database: PortfolioDatabase?
        do {
            let opened = try open()
            entries = try opened.entries()
            shares = try opened.shares()
            complete = try opened.isComplete()
            database = opened
        } catch PortfolioError.newerVersion {
            problem = .newerVersion
        } catch PortfolioError.damaged {
            problem = .damaged
        } catch {
            problem = .unreadable
        }
        self.database = database
        self.catalog = catalog
        prices = PriceBook(catalog: catalog)
    }

    var available: Bool { database != nil }

    // MARK: Changes

    /// False if the card was not saved. `scan`: the scanned card it is added from, so that it can be undone there.
    @discardableResult
    func add(_ card: Card, version: String, scan: UUID? = nil) -> Bool {
        guard let copy = save([card.id], { try $0.add(SavedCard(card), version: version)[0] }) else { return false }
        if let scan { additions.append(Addition(scan: scan, copy: copy, cardID: card.id, version: version)) }
        prices.load([card.id])
        return true
    }

    /// Takes away the copy that was added last from this scan. False, and nothing changed, if there is none or it was not saved.
    @discardableResult
    func undo(scan: UUID, version: String) -> Bool {
        guard let addition = additions.last(where: { $0.scan == scan && $0.version == version }) else { return false }
        return save([addition.cardID]) { try $0.remove([addition.copy]) } != nil
    }

    // What an entry had when the user looked at it is what they changed: one more or less, or these copies. So nothing is undone that another
    // device did meanwhile.

    /// 0 removes the entry. Fewer copies take the newest: those from before are the ones that stay.
    @discardableResult
    func setQuantity(_ quantity: Int, of entry: PortfolioEntry) -> Bool {
        let more = max(quantity, 0) - entry.quantity
        if more == 0 { return true }
        // One less is the newest there is now: with two quick taps the second one is still about the first one's quantity.
        let copies = quantity > 0 ? self.entry(entry.id)?.copies ?? [] : entry.copies
        return save([entry.card.id]) { database in
            if more > 0 { try database.add(entry.card, version: entry.version, count: more) } else { try database.remove(copies.prefix(-more).map(\.id)) }
        } != nil
    }

    /// The entry that now holds the cards: another one, if there already was one of that version.
    func changeVersion(of entry: PortfolioEntry, to version: String) -> PortfolioEntry? {
        guard version != entry.version else { return self.entry(entry.id) }
        guard save([entry.card.id], { try $0.change(entry.copies.map(\.id), to: version) }) != nil else { return nil }
        let id = PortfolioEntry.ID(cardID: entry.card.id, version: version)
        moved[entry.id] = id
        moved[id] = nil
        return self.entry(id)
    }

    @discardableResult
    func remove(_ entry: PortfolioEntry) -> Bool { setQuantity(0, of: entry) }

    /// "" removes it.
    @discardableResult
    func setCondition(_ condition: String, of copies: [PortfolioCopy], in entry: PortfolioEntry) -> Bool {
        save([entry.card.id]) { try $0.change(copies.map(\.id), condition: condition) } != nil
    }

    /// Takes away the newest of the copies in this condition. False, and nothing changed, if there is none or it was not saved.
    @discardableResult
    func removeOne(of entry: PortfolioEntry, condition: String) -> Bool {
        guard let copy = self.entry(entry.id)?.copies.first(where: { $0.condition == condition }) else { return false }
        return save([entry.card.id]) { try $0.remove([copy.id]) } != nil
    }

    // MARK: Trades

    /// Takes our copies out and puts the cards we get in, and empties the comparison, all of it or nothing.
    func finishTrade(_ cards: [TradeCard], taking: [TradedCopy]) -> TradeResult {
        let ids = Set(cards.map(\.card.id) + taking.map(\.cardID)), before = additions
        do {
            let trade = try commit(ids) { try $0.finishTrade(cards, taking: taking) }
            additionsBeforeTrade = before
            return .done(trade)
        } catch TradeError.changed {
            // A sync may have saved something that hasn't been read yet.
            changes += 1
            read(ids)
            return .changed
        } catch {
            saveFailed = true
            return .failed
        }
    }

    /// False, and nothing changed, if it was not saved.
    func undoTrade(_ trade: FinishedTrade) -> Bool {
        let kept = additions, back = Set(trade.removedCopies)
        // The scanned cards whose copies come back have added them again, in their old place. What was added since comes after.
        let now = Dictionary(uniqueKeysWithValues: additions.map { ($0.copy, $0) }), old = Set(additionsBeforeTrade.map(\.copy))
        additions = additionsBeforeTrade.compactMap { now[$0.copy] ?? (back.contains($0.copy) ? $0 : nil) } + additions.filter { !old.contains($0.copy) }
        if save(trade.cardIDs, { try $0.undoTrade(trade) }) != nil { return true }
        additions = kept
        return false
    }

    /// The change and what the cards then have. Nil if it wasn't saved.
    private func save<T>(_ cardIDs: Set<String>, _ change: (PortfolioDatabase) throws -> T) -> T? {
        do { return try commit(cardIDs, change) } catch {
            saveFailed = true
            return nil
        }
    }

    private func commit<T>(_ cardIDs: Set<String>, _ change: (PortfolioDatabase) throws -> T) throws -> T {
        guard let database else { throw CocoaError(.fileNoSuchFile) }
        let result = try change(database)
        // From here on it is saved, whatever happens: saying otherwise would make the user do it once more.
        changes += 1
        read(cardIDs)
        changed()
        return result
    }

    /// Shows what is saved of these cards.
    private func read(_ cardIDs: Set<String>) {
        if let now = try? database?.entries(of: cardIDs) {
            show((entries.filter { !cardIDs.contains($0.card.id) } + now).sorted(by: PortfolioEntry.isNewer))
        } else {
            Task { await reload() }
        }
    }

    /// After a sync. Read in the background, because it can be thousands of cards.
    func reload() async {
        guard let database else { return }
        while true {
            let before = changes
            guard let read = try? await Task.detached(priority: .utility, operation: {
                (try await database.currentEntries(), try database.isComplete(), try database.shares())
            }).value else { return }
            // Something was changed here while it was read: then this isn't what is saved.
            guard before == changes else { continue }
            if read.0 != entries { show(read.0) }
            if read.1 != complete { complete = read.1 }
            if read.2 != shares { shares = read.2 }
            return await prices.prepare(entries.map(\.card.id))
        }
    }

    private func show(_ new: [PortfolioEntry]) {
        entries = new
        defer { shown() }
        // An entry that is there again stands for itself.
        if !moved.isEmpty { for entry in new { moved[entry.id] = nil } }
        guard !additions.isEmpty else { return }
        // Those that are gone are forgotten, wherever they were removed, and the others have the version they have now.
        let added = Set(additions.map(\.copy))
        var versions: [String: String] = [:]
        for entry in new { for copy in entry.copies where added.contains(copy.id) { versions[copy.id] = entry.version } }
        additions = additions.compactMap { addition in
            versions[addition.copy].map { Addition(scan: addition.scan, copy: addition.copy, cardID: addition.cardID, version: $0) }
        }
    }

    /// Cards with something that hasn't reached the server. Nil: it can't be told.
    var unsent: Int? {
        _ = entries
        return try? database?.unsent()
    }

    // MARK: Reading

    func entry(_ id: PortfolioEntry.ID) -> PortfolioEntry? { entries.first { $0.id == id } }

    /// The entry that holds the cards of this one now, for a screen that stays open while its version is changed elsewhere.
    func current(_ id: PortfolioEntry.ID) -> PortfolioEntry? {
        var id = id
        while true {
            if let entry = entry(id) { return entry }
            guard let next = moved[id] else { return nil }
            id = next
        }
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

    /// What all copies of an entry are worth, each in its own condition. Nil without a price.
    func worth(of entry: PortfolioEntry) -> Worth? {
        guard let price = prices[entry.card.id]?.price(for: entry.version), let full = price.cents else { return nil }
        let shares = shares
        var worth = Worth(cents: 0, calculated: false)
        for copy in entry.copies {
            let cents = Self.cents(of: price, full: full, condition: copy.condition, shares)
            worth.cents += cents
            if cents != full { worth.calculated = true }
        }
        return worth
    }

    /// What one copy is worth, by the same rule.
    func worth(of cardID: String, version: String, condition: String) -> Worth? {
        guard let price = prices[cardID]?.price(for: version), let full = price.cents else { return nil }
        let cents = Self.cents(of: price, full: full, condition: condition, shares)
        return Worth(cents: cents, calculated: cents != full)
    }

    private static func cents(of price: VersionPrice, full: Int, condition: String, _ shares: ConditionShares) -> Int {
        // Most have no condition, and nothing is looked up for them.
        condition.isEmpty ? full : shares.cents(of: price, condition: condition) ?? full
    }

    /// What `worth(of:)` is made of, one part for each condition. Empty when it is the price as it is: there is nothing to show then.
    func parts(of entry: PortfolioEntry) -> [WorthPart] {
        guard worth(of: entry)?.calculated == true, let price = prices[entry.card.id]?.price(for: entry.version), let full = price.cents
        else { return [] }
        let shares = shares
        return CardCondition.counts(entry.copies).map {
            let each = shares.cents(of: price, condition: $0.code) ?? full
            return WorthPart(code: $0.code, count: $0.count, price: full, each: each,
                             share: each == full ? nil : shares.share(of: price, condition: $0.code))
        }
    }

    /// `worth(of:)` in euro, to sort by.
    func value(of entry: PortfolioEntry) -> Double? { worth(of: entry)?.euro }

    var totals: Totals { totals(of: entries) }

    func totals(of entries: [PortfolioEntry]) -> Totals {
        var totals = Totals(), cents = 0
        for entry in entries {
            totals.cards += entry.quantity
            if let worth = worth(of: entry) { cents += worth.cents } else { totals.unpriced += entry.quantity }
        }
        totals.value = Double(cents) / 100
        return totals
    }

    /// What the copies added after a day are worth, in cents.
    func worth(addedAfter day: Day) -> Int {
        entries.reduce(0) { sum, entry in
            guard let price = prices[entry.card.id]?.price(for: entry.version) else { return sum }
            // Newest first.
            return sum + entry.copies.prefix { Day($0.addedAt) > day }.reduce(0) { $0 + (shares.cents(of: price, condition: $1.condition) ?? 0) }
        }
    }

    /// A card the scanner found, with the names, number and versions that the server has.
    func named(_ card: Card) -> Card {
        guard let saved = catalog.card(card.id) else { return card }
        // "001/198" or "#044"
        let parts = saved.number.split(separator: "/", maxSplits: 1), plain = saved.number.hasPrefix("#")
        return Card(id: card.id, name: saved.name, number: plain ? String(saved.number.dropFirst()) : String(parts.first ?? ""), setID: card.setID,
                    setName: saved.setName, official: plain || parts.count < 2 ? 0 : Int(parts[1]) ?? 0, refs: card.refs, printed: card.printed,
                    versions: saved.versions.isEmpty ? card.versions : saved.versions, reprinted: card.reprinted, stamped: card.stamped,
                    illustrator: card.illustrator, numberOnRight: card.numberOnRight)
    }
}

extension SavedCard {
    /// A card of the scanner's list, as the portfolio saves it.
    init(_ card: Card) {
        self.init(id: card.id, name: card.name, number: card.displayNumber, setID: card.setID, setName: card.setName, versions: card.versions)
    }

    /// Language and set id: two languages can have the same set id.
    var setKey: String { "\(id.prefix { $0 != "/" })/\(setID)" }
}
