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
        /// The saved scan it was added from, if that says which card the scan showed.
        var stamp: String?
    }

    /// A copy that `takeBack` took away, with what it takes to put it back.
    struct Taken: Equatable {
        let copy: PortfolioDatabase.NewCopy
        let stamp: String?
    }

    /// What one or more copies are worth.
    struct Worth: Equatable {
        var cents: Int
        /// Not the price as it is: at least one copy is worth another amount, because of its condition.
        var calculated: Bool
        var euro: Double { Double(cents) / 100 }
    }

    /// The copies of a line, which are in one condition or graded alike.
    struct WorthPart: Equatable {
        let code: String
        let count: Int
        /// The price of one copy as it is, and what one in this condition is worth, in cents.
        let price: Int, each: Int
        /// The share of the price, in percent. Nil: they are worth the price as it is.
        let share: Int?
        /// Then the price is that of a card that isn't graded: there are none for graded ones.
        let graded: Bool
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
    /// `entries` by card, so that a card's page doesn't look through thousands each time it is drawn.
    @ObservationIgnored private var byCard: [String: [PortfolioEntry]] = [:]
    /// Cards of which we have more than one version.
    private(set) var several: Set<String> = []
    /// What a copy in each condition is worth of the usual price.
    private(set) var shares = ConditionShares()
    private(set) var gradings = GradingList()
    /// The copies added by scanning since the app was opened that are still in the portfolio, oldest first. Only in memory.
    private(set) var additions: [Addition] = [] { didSet { answers?.follow(additions + tradedAway) } }
    /// Those that left in a finished trade: they were the right cards all the same.
    @ObservationIgnored private var tradedAway: [Addition] = []
    /// Tells the scanner's log which saved scans the additions say the answer of.
    @ObservationIgnored var answers: ScanAnswers?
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
    @ObservationIgnored let catalog: Catalog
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
            gradings = GradingList(companies: try opened.gradingCompanies())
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
        byCard = Dictionary(grouping: entries, by: \.card.id)
        several = Self.several(byCard)
    }

    var available: Bool { database != nil }

    // MARK: Changes

    /// False if the card was not saved. `scan`: the scanned card it is added from, so that it can be undone there. `stamp`: the saved scan.
    @discardableResult
    func add(_ card: Card, version: String, scan: UUID? = nil, stamp: String? = nil) -> Bool {
        guard let copy = save([card.id], { try $0.add(SavedCard(card), version: version)[0] }) else { return false }
        if let scan { additions.append(Addition(scan: scan, copy: copy, cardID: card.id, version: version, stamp: stamp)) }
        prices.load([card.id])
        return true
    }

    /// Takes away the copy that was added last from this scan. False, and nothing changed, if there is none or it was not saved.
    @discardableResult
    func undo(scan: UUID, version: String) -> Bool {
        guard let addition = additions.last(where: { $0.scan == scan && $0.version == version }) else { return false }
        return save([addition.cardID]) { try $0.remove([addition.copy]) } != nil
    }

    /// Takes away every copy added from this scan, all or none. Nil if that was not saved.
    func takeBack(scan: UUID) -> [Taken]? {
        let added = additions.filter { $0.scan == scan }
        if added.isEmpty { return [] }
        // As they are in the portfolio now.
        let taken = added.compactMap { addition in
            entries(of: addition.cardID).lazy.compactMap { entry in
                entry.copies.first { $0.id == addition.copy }.map {
                    Taken(copy: .init(version: entry.version, condition: $0.condition, grading: $0.grading), stamp: addition.stamp)
                }
            }.first
        }
        guard save(Set(added.map(\.cardID)), { try $0.remove(added.map(\.copy)) }) != nil else { return nil }
        return taken
    }

    /// Adds them again, as new copies that were added from this scan. False, and nothing added, if they were not saved.
    func putBack(_ taken: [Taken], card: Card, scan: UUID) -> Bool {
        if taken.isEmpty { return true }
        guard let copies = save([card.id], { try $0.add(SavedCard(card), copies: taken.map(\.copy)) }) else { return false }
        additions += zip(taken, copies).map {
            Addition(scan: scan, copy: $1, cardID: card.id, version: $0.copy.version, stamp: $0.stamp)
        }
        prices.load([card.id])
        return true
    }

    // What the user looked at is what they changed: these copies, as they were. So nothing is undone that another device did meanwhile.

    /// What came of a change to copies on the screen.
    enum CopyResult {
        case done
        /// A copy isn't as it was shown. Nothing was changed, and what is saved is shown now.
        case changed
        /// It was not saved.
        case failed
    }

    enum Which { case one, all }

    /// Every copy of these lines, or none.
    func change(_ lines: [CopyLine], _ change: CopyChange) -> CopyResult {
        apply(Set(lines.map(\.cardID))) { try $0.change(lines.flatMap(\.shown), change) }
    }

    /// One of the line's copies, the newest, or all of them. When that one is gone, no other one is taken instead.
    func change(_ line: CopyLine, _ which: Which, _ change: CopyChange) -> CopyResult {
        which == .all ? self.change([line], change) : apply([line.cardID]) { try $0.change([line.shown[0]], change) }
    }

    /// One more in the line's version and condition, or graded as they are. Never with the number, which is one slab's own. False if it was not saved.
    func addOne(like line: CopyLine, _ card: SavedCard) -> Bool {
        // The server refuses a grade that isn't in the list.
        add(card, version: line.version, condition: line.condition, grading: line.grading.flatMap { gradings.isKnown($0) ? $0.withoutNumber : nil })
    }

    /// False if it was not saved.
    func add(_ card: SavedCard, version: String) -> Bool { add(card, version: version, condition: "") }

    private func add(_ card: SavedCard, version: String, condition: String, grading: Grading? = nil) -> Bool {
        guard save([card.id], { _ = try $0.add(card, version: version, condition: condition, grading: grading) }) != nil else { return false }
        prices.load([card.id])
        return true
    }

    /// Every copy of the entry that is still there, whatever was done to it.
    @discardableResult
    func remove(_ entry: PortfolioEntry) -> Bool {
        save([entry.card.id]) { try $0.remove(entry.copies.map(\.id)) } != nil
    }

    private func apply(_ cardIDs: Set<String>, _ change: (PortfolioDatabase) throws -> Void) -> CopyResult {
        do {
            try commit(cardIDs, change)
            return .done
        } catch PortfolioError.changed {
            // A sync may have saved something that hasn't been read yet.
            changes += 1
            read(cardIDs)
            return .changed
        } catch {
            saveFailed = true
            return .failed
        }
    }

    // MARK: Trades

    /// Takes our copies out and puts the cards we get in, and empties the comparison, all of it or nothing.
    func finishTrade(_ cards: [TradeCard], taking: [ShownCopy]) -> TradeResult {
        let ids = Set(cards.map(\.card.id) + taking.map(\.cardID)), before = additions
        // Set aside before the copies go, so that their going takes no answer back.
        let away = tradedAway, leaving = Set(taking.map(\.id))
        tradedAway += additions.filter { leaving.contains($0.copy) }
        do {
            let trade = try commit(ids) { try $0.finishTrade(cards, taking: taking) }
            additionsBeforeTrade = before
            // The cards that came in from a scan are added from it, like any other.
            additions += trade.arrived.compactMap { card, copy in
                card.stamp.map { Addition(scan: card.id, copy: copy, cardID: card.card.id, version: card.version, stamp: $0) }
            }
            return .done(trade)
        } catch PortfolioError.changed {
            tradedAway = away
            // A sync may have saved something that hasn't been read yet.
            changes += 1
            read(ids)
            return .changed
        } catch {
            tradedAway = away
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
        if save(trade.cardIDs, { try $0.undoTrade(trade) }) != nil {
            // Those that came back are additions again.
            tradedAway.removeAll { back.contains($0.copy) }
            return true
        }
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
                (try await database.currentEntries(), try database.isComplete(), try database.shares(), try database.gradingCompanies())
            }).value else { return }
            // Something was changed here while it was read: then this isn't what is saved.
            guard before == changes else { continue }
            // Before the entries, so that whoever follows them has the list that goes with them.
            let list = GradingList(companies: read.3)
            if list != gradings { gradings = list }
            if read.0 != entries { show(read.0) }
            if read.1 != complete { complete = read.1 }
            if read.2 != shares { shares = read.2 }
            return await prices.prepare(entries.map(\.card.id))
        }
    }

    private func show(_ new: [PortfolioEntry]) {
        byCard = Dictionary(grouping: new, by: \.card.id)
        entries = new
        let now = Self.several(byCard)
        if now != several { several = now }
        defer { shown() }
        guard !additions.isEmpty else { return }
        // Those that are gone are forgotten, wherever they were removed, and the others have the version they have now.
        let added = Set(additions.map(\.copy))
        var versions: [String: String] = [:]
        for entry in new { for copy in entry.copies where added.contains(copy.id) { versions[copy.id] = entry.version } }
        additions = additions.compactMap { addition in
            guard let version = versions[addition.copy] else { return nil }
            var now = addition
            now.version = version
            return now
        }
    }

    private static func several(_ byCard: [String: [PortfolioEntry]]) -> Set<String> {
        Set(byCard.lazy.filter { $0.value.count > 1 }.map(\.key))
    }

    /// Cards with something that hasn't reached the server. Nil: it can't be told.
    var unsent: Int? {
        _ = entries
        return try? database?.unsent()
    }

    // MARK: Reading

    func entry(_ id: PortfolioEntry.ID) -> PortfolioEntry? { entries.first { $0.id == id } }

    /// The card's entries, one for each version, in the order of `entries`.
    func entries(of cardID: String) -> [PortfolioEntry] {
        // What draws them is drawn again when they change.
        _ = entries
        return byCard[cardID] ?? []
    }

    /// How many of each version of a card are owned.
    func owned(_ cardID: String) -> [String: Int] {
        entries(of: cardID).reduce(into: [:]) { $0[$1.version, default: 0] += $1.quantity }
    }

    /// How many copies of each version were added from a scan and are still there.
    func added(from scan: UUID) -> [String: Int] {
        additions.reduce(into: [:]) { added, addition in
            if addition.scan == scan { added[addition.version, default: 0] += 1 }
        }
    }

    /// What all copies of an entry are worth, each in its own condition or graded. Nil without a price.
    func worth(of entry: PortfolioEntry) -> Worth? {
        guard let price = prices[entry.card.id]?.price(for: entry.version), let full = price.cents else { return nil }
        let shares = shares
        var worth = Worth(cents: 0, calculated: false)
        for copy in entry.copies {
            let cents = Self.cents(of: price, full: full, condition: copy.condition, graded: copy.grading != nil, shares)
            worth.cents += cents
            if cents != full { worth.calculated = true }
        }
        return worth
    }

    /// What one copy is worth, by the same rule.
    func worth(of cardID: String, version: String, condition: String, graded: Bool) -> Worth? {
        guard let price = prices[cardID]?.price(for: version), let full = price.cents else { return nil }
        let cents = Self.cents(of: price, full: full, condition: condition, graded: graded, shares)
        return Worth(cents: cents, calculated: cents != full)
    }

    private static func cents(of price: VersionPrice, full: Int, condition: String, graded: Bool, _ shares: ConditionShares) -> Int {
        // Most have no condition, and nothing is looked up for them.
        condition.isEmpty ? full : shares.cents(of: price, condition: condition, graded: graded) ?? full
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
            return sum + entry.copies.prefix { Day($0.addedAt) > day }.reduce(0) { $0 + (shares.cents(of: price, condition: $1.condition, graded: $1.grading != nil) ?? 0) }
        }
    }

    /// A card the scanner found, with the names, number and versions that the server has.
    func named(_ card: Card) -> Card {
        guard let saved = catalog.card(card.id) else { return card }
        let known = Card(saved)
        return Card(id: card.id, name: known.name, number: known.number, setID: card.setID, setName: known.setName, official: known.official,
                    pictured: card.pictured, printed: card.printed, versions: known.versions.isEmpty ? card.versions : known.versions,
                    reprinted: card.reprinted, stamped: card.stamped, illustrator: card.illustrator, numberOnRight: card.numberOnRight)
    }
}

nonisolated extension Card {
    /// A card as the portfolio or the catalog has it, with what the scanner's list has of it. It knows nothing about how to recognise it.
    init(_ saved: SavedCard) {
        // "001/198" or "#044"
        let parts = saved.number.split(separator: "/", maxSplits: 1), plain = saved.number.hasPrefix("#")
        self.init(id: saved.id, name: saved.name, number: plain ? String(saved.number.dropFirst()) : String(parts.first ?? ""), setID: saved.setID,
                  setName: saved.setName, official: plain || parts.count < 2 ? 0 : Int(parts[1]) ?? 0, printed: nil, versions: saved.versions)
    }
}

extension SavedCard {
    /// A card of the scanner's list, as the portfolio saves it.
    init(_ card: Card) {
        self.init(id: card.id, name: card.name, number: card.displayNumber, setID: card.setID, setName: card.setName, versions: card.versions)
    }

    /// Language and set id: two languages can have the same set id.
    nonisolated var setKey: String { "\(id.prefix { $0 != "/" })/\(setID)" }
}
