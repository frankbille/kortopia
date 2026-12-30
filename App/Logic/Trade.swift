import CardScanner
import Foundation
import KortopiaKit
import Observation

/// The two sides of a trade between two people: what is scanned in trade mode. One item is one physical card. The portfolio is only read.
@Observable
final class Trade {
    /// What the two sides are, and what they are worth.
    struct Comparison: Equatable {
        struct Row: Equatable, Identifiable {
            let card: TradeCard
            let worth: Portfolio.Worth?
            /// Its prices have come: without a worth it has no price.
            let known: Bool
            var id: UUID { card.id }
        }

        struct Half: Equatable {
            var rows: [Row] = []
            var cents = 0
            /// Cards without a price, so not in `cents`.
            var unpriced = 0
        }

        var ours = Half(), theirs = Half()

        subscript(side: TradeCard.Side) -> Half { side == .ours ? ours : theirs }
    }

    /// A card that has been out of view this long is another one when it is seen again. The recogniser reports a card again after 0.4 s,
    /// which also happens to one that is held still, by a hand or a reflection.
    static let away: TimeInterval = 0.8

    private(set) var isOn = false
    /// The highest place first.
    private(set) var cards: [TradeCard] = []
    /// Rises with every card added by scanning: for the haptic and the announcement.
    private(set) var scans = 0
    private(set) var latestID: UUID?
    /// The card looked at closely, in a sheet.
    var opened: UUID?
    /// The list that is in front of the camera on an iPhone.
    var list: TradeCard.Side?

    /// What was removed, the latest last, until the next card is scanned.
    private var removals: [[TradeCard]] = []
    /// The card that was scanned last and hasn't been away since.
    @ObservationIgnored private(set) var inView: String?
    @ObservationIgnored private var gone: Date?
    /// When a card was last added, moved or removed here.
    @ObservationIgnored private var changed: Date?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private let portfolio: Portfolio
    @ObservationIgnored private let now: () -> Date

    init(portfolio: Portfolio, now: @escaping () -> Date = Date.init) {
        self.portfolio = portfolio
        self.now = now
        portfolio.shown = { [weak self] in self?.follow() }
    }

    /// Something is in front of the camera.
    var covered: Bool { opened != nil || list != nil }

    /// Reads the saved cards, once. Without them, or a database, the comparison is only in memory: scanning goes on.
    func load() {
        guard !loaded else { return }
        loaded = true
        cards = (try? portfolio.database?.tradeCards()) ?? []
        follow()
        portfolio.prices.load(cards.map(\.card.id))
    }

    func turnOn() {
        load()
        isOn = true
    }

    /// The cards stay.
    func turnOff() {
        isOn = false
        opened = nil
        list = nil
    }

    /// Called for every update of the scanner, to tell if the last card has been away.
    func look(present: Bool) {
        if !present {
            if gone == nil { gone = now() }
        } else if let since = gone {
            if now().timeIntervalSince(since) >= Self.away { inView = nil }
            gone = nil
        }
    }

    /// Adds the card at the top of the side it is guessed to be on. False, and nothing changed, if it is the one that never was away.
    /// - Parameter version: chosen by the user.
    @discardableResult
    func scanned(_ card: Card, version: String? = nil, numberOnly: Bool = false) -> Bool {
        guard card.id != inView else { return false }
        load()
        inView = card.id
        // Ours, while we own more of it than is on our side already.
        let ours = portfolio.owned(card.id).values.reduce(0, +) > cards.count { $0.side == .ours && $0.card.id == card.id }
        var new = TradeCard(card: SavedCard(card), side: ours ? .ours : .theirs, version: version ?? "", versionChosen: version != nil,
                            numberOnly: numberOnly, place: top)
        settle(&new)
        removals = []
        change { cards.append(new) }
        changed = now()
        latestID = new.id
        scans += 1
        portfolio.prices.load([card.id], with: cards.map(\.card.id))
        return true
    }

    /// The last scanned card, if it is still there.
    var latest: TradeCard? { latestID.flatMap { row($0)?.card } }

    // MARK: Changes by hand

    /// Looks at a card closely. False right after the cards have changed places: it may not be the one that was tapped.
    @discardableResult
    func open(_ id: UUID) -> Bool {
        guard !paused, cards.contains(where: { $0.id == id }) else { return false }
        opened = id
        return true
    }

    /// To the top of the other side. False right after another change.
    @discardableResult
    func move(_ id: UUID) -> Bool {
        guard !paused else { return false }
        let place = top
        guard update(id, { $0.side = $0.side.other; $0.place = place }) else { return false }
        changed = now()
        return true
    }

    func setVersion(_ version: String, of id: UUID) {
        update(id) { $0.version = version; $0.versionChosen = true }
    }

    /// "" is a choice too.
    func setCondition(_ condition: String, of id: UUID) {
        // The version on the screen is what they meant.
        update(id) { $0.condition = condition; $0.conditionChosen = true; $0.versionChosen = true }
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        guard !paused, let card = cards.first(where: { $0.id == id }) else { return false }
        take([card])
        return true
    }

    func clear() {
        if !cards.isEmpty { take(cards) }
    }

    /// The latest removal, while it can be undone.
    var lastRemoval: [TradeCard]? { removals.last }

    @discardableResult
    func undoRemoval() -> Bool {
        guard !paused, let back = removals.popLast() else { return false }
        change {
            for var card in back.sorted(by: { $0.place < $1.place }) {
                // Another card may mean its copy by now.
                if card.side == .ours, let copy = card.copy, cards.contains(where: { $0.side == .ours && $0.copy == copy }) {
                    settle(&card)
                }
                cards.append(card)
            }
        }
        changed = now()
        return true
    }

    private func take(_ taken: [TradeCard]) {
        let ids = Set(taken.map(\.id))
        removals.append(taken)
        change { cards.removeAll { ids.contains($0.id) } }
        if let opened, ids.contains(opened) { self.opened = nil }
        changed = now()
    }

    /// Changes a card as it is shown, and guesses again what wasn't chosen.
    @discardableResult
    private func update(_ id: UUID, _ work: (inout TradeCard) -> Void) -> Bool {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return false }
        var card = cards[index]
        work(&card)
        settle(&card)
        change { cards[index] = card }
        return true
    }

    /// Saves what became different. What can't be saved is kept in memory, without a word: a trade goes on.
    private func change(_ work: () -> Void) {
        let before = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        work()
        cards.sort { $0.place > $1.place }
        let new = cards.filter { before[$0.id] != $0 }
        let gone = Set(before.keys).subtracting(cards.map(\.id))
        if !new.isEmpty || !gone.isEmpty { try? portfolio.database?.saveTrade(new, removing: Array(gone)) }
    }

    /// The place above all, also above those that can come back.
    private var top: Int { ((cards + removals.joined()).map(\.place).max() ?? 0) + 1 }

    private var paused: Bool {
        // Not after the clock was set back: that would last until it has caught up.
        changed.map { (0..<ScanModel.pause).contains(now().timeIntervalSince($0)) } ?? false
    }

    /// Which copy is meant, on our side, and what the card counts as. What the user chose narrows it down.
    private func settle(_ card: inout TradeCard) {
        let version = card.versionChosen ? card.version : nil, condition = card.conditionChosen ? card.condition : nil
        var meant: (version: String, copy: PortfolioCopy)?
        if card.side == .ours {
            let taken = Set(cards.filter { $0.id != card.id && $0.side == .ours }.compactMap(\.copy))
            var free: [(version: String, copy: PortfolioCopy)] = []
            for entry in portfolio.entries where entry.card.id == card.card.id && (version ?? entry.version) == entry.version {
                for copy in entry.copies where !taken.contains(copy.id) && (condition ?? copy.condition) == copy.condition {
                    free.append((entry.version, copy))
                }
            }
            free.sort { $0.copy.isNewer(than: $1.copy) }
            meant = Self.most(Self.most(free) { $0.version }) { $0.copy.condition }.first
        }
        card.copy = meant?.copy.id
        card.version = meant?.version ?? version ?? card.card.versions.first ?? ""
        card.condition = meant?.copy.condition ?? condition ?? ""
    }

    /// Gives our cards the version and condition that their copy in the portfolio has now, so that they are worth the same as there. They keep
    /// them if the copy goes.
    private func follow() {
        let ours = (cards + removals.joined()).filter { $0.side == .ours && $0.copy != nil }
        guard !ours.isEmpty else { return }
        let ids = Set(ours.map(\.card.id)), copies = Set(ours.compactMap(\.copy))
        var found: [String: (version: String, condition: String)] = [:]
        for entry in portfolio.entries where ids.contains(entry.card.id) {
            for copy in entry.copies where copies.contains(copy.id) { found[copy.id] = (entry.version, copy.condition) }
        }
        func current(_ card: TradeCard) -> TradeCard {
            guard card.side == .ours, let now = card.copy.flatMap({ found[$0] }) else { return card }
            var card = card
            (card.version, card.condition) = now
            return card
        }
        let new = cards.map(current)
        if new != cards { change { cards = new } }
        removals = removals.map { $0.map(current) }
    }

    /// Those of the largest group, in their order. Of groups as large, the one that comes first.
    private static func most<T>(_ list: [T], by key: (T) -> String) -> [T] {
        let counts = list.reduce(into: [String: Int]()) { $0[key($1), default: 0] += 1 }
        let largest = counts.values.max()
        guard let best = list.first(where: { counts[key($0)] == largest }).map(key) else { return [] }
        return list.filter { key($0) == best }
    }

    // MARK: Reading

    private func rows(_ cards: [TradeCard]) -> [Comparison.Row] {
        cards.map {
            Comparison.Row(card: $0, worth: portfolio.worth(of: $0.card.id, version: $0.version, condition: $0.condition),
                           known: portfolio.prices[$0.card.id] != nil)
        }
    }

    func row(_ id: UUID) -> Comparison.Row? { rows(cards.filter { $0.id == id }).first }

    var comparison: Comparison {
        var comparison = Comparison()
        for row in rows(cards) {
            var half = comparison[row.card.side]
            half.rows.append(row)
            if let worth = row.worth { half.cents += worth.cents } else { half.unpriced += 1 }
            if row.card.side == .ours { comparison.ours = half } else { comparison.theirs = half }
        }
        return comparison
    }
}
