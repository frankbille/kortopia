import CardScanner
import Foundation
import KortopiaKit
import Observation

/// The two sides of a trade between two people: what is scanned in trade mode. One item is one physical card. The portfolio is only read, until
/// the user finishes the trade, or undoes that.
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
            /// In euro.
            var cents = 0.0
            /// Cards without a price, so not in `cents`.
            var unpriced = 0
            /// As `Portfolio.Worth.sources`.
            var sources: Set<String> = []
        }

        var ours = Half(), theirs = Half()

        subscript(side: TradeCard.Side) -> Half { side == .ours ? ours : theirs }
    }

    /// A trade that was finished, as it was shown, and what undoes it.
    struct Finished {
        let plan: TradePlan
        let trade: FinishedTrade
    }

    /// A card that has been out of view this long is another one when it is seen again. The recogniser reports a card again after 0.4 s,
    /// which also happens to one that is held still, by a hand or a reflection.
    static let away: TimeInterval = 0.8
    /// How long a removal can be undone, after which the screen is as it was.
    static let undoTime: Duration = .seconds(5)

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
    /// The overview is open: what finishing does, as shown. It follows the portfolio.
    private(set) var plan: TradePlan?
    /// The plan has become another one while the user looked at it.
    private(set) var planChanged = false
    /// The last trade, while it can be undone: until the next card is scanned in trade mode. Only in memory, like what was removed.
    private(set) var finished: Finished?
    /// The sheet with the overview, or after confirming what was done.
    private(set) var reviewing = false

    /// What was removed, the latest last, for `undoTime` and never past the next scan.
    private var removals: [[TradeCard]] = []
    /// Asked when the time is up: true, and the undo waits once more. For those who need longer to reach it.
    @ObservationIgnored var undoStays: () -> Bool = { false }
    @ObservationIgnored private var undoTimer: Task<Void, Never>?
    /// The card that was scanned last and hasn't been away since.
    @ObservationIgnored private(set) var inView: String?
    /// The cards chosen by hand that haven't been away since: any of them may be the one that is held, and the scanner reporting it says
    /// nothing new.
    @ObservationIgnored private var chosenInView: Set<String> = []
    /// Since when no card has been in view, as far as the scanner has looked.
    @ObservationIgnored private var gone: Date?
    /// While the portfolio is being changed here: what it shows then isn't something to follow.
    @ObservationIgnored private var finishing = false
    /// When a card was last added, moved or removed here, or the overview became another one.
    @ObservationIgnored private var changed: Date?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private let portfolio: Portfolio
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    init(portfolio: Portfolio, now: @escaping () -> Date = Date.init,
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.portfolio = portfolio
        self.now = now
        self.sleep = sleep
        portfolio.shown = { [weak self] in self?.follow() }
    }

    /// Something is in front of the camera.
    var covered: Bool { opened != nil || list != nil || reviewing }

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
        forgetRemovals()
        closeReview()
    }

    /// Ends the trade: no cards, nothing to undo, and out of the mode. The portfolio isn't touched.
    func cancel() {
        change { cards = [] }
        latestID = nil
        // The card that is held can begin the next trade.
        (inView, chosenInView, gone) = (nil, [], nil)
        turnOff()
    }

    /// Called for every update of the scanner, to tell if the cards in the hand have been away.
    func look(present: Bool) {
        let time = now()
        if let gone, time.timeIntervalSince(gone) >= Self.away { (inView, chosenInView) = (nil, []) }
        gone = present ? nil : gone ?? time
    }

    /// Nothing was scanned for a while: the search, another screen or the app in the background. Nobody saw whether the card was away, so
    /// that time doesn't count.
    func scansAgain() { gone = nil }

    /// It is the card that was scanned last, or one that was chosen by hand, and hasn't been away since.
    func holds(_ card: Card) -> Bool { card.id == inView || chosenInView.contains(card.id) }

    /// Chosen by hand and not away since: the scanner reporting it says nothing new, and a question that leaves
    /// it out doesn't replace it.
    func chosenByHand(_ card: Card) -> Bool { chosenInView.contains(card.id) }

    /// Adds the card at the top of the side it is guessed to be on. False, and nothing changed, if it is the one that never
    /// was away, scanned or chosen by hand.
    /// - Parameter version: chosen by the user.
    /// - Parameter stamp: of the saved scan.
    @discardableResult
    func scanned(_ card: Card, version: String? = nil, numberOnly: Bool = false, stamp: String? = nil) -> Bool {
        guard !holds(card) else { return false }
        // Another card has taken the place of those before it.
        (inView, chosenInView) = (card.id, [])
        return add(card, version: version, numberOnly: numberOnly, stamp: stamp)
    }

    /// The last scanned card, if it is still there.
    var latest: TradeCard? { latestID.flatMap { row($0)?.card } }

    /// A card chosen by hand in the search. Every choice adds a card, and the guard of the scanned card (`inView`) is left
    /// untouched. The choice sets a guard of its own (`chosenInView`): the camera can report the still-held card, and that
    /// must not add it a second time. It ends like the scanned card's: when the card has been away, or another one is scanned.
    @discardableResult
    func chosen(_ card: Card, version: String? = nil) -> Bool {
        chosenInView.insert(card.id)
        scansAgain()
        return add(card, version: version, numberOnly: false, stamp: nil)
    }

    /// Adds the card at the top of the side it is guessed to be on, and tells what changed.
    @discardableResult
    private func add(_ card: Card, version: String?, numberOnly: Bool, stamp: String?) -> Bool {
        load()
        // Ours, while we own more of it than is on our side already.
        let ours = portfolio.owned(card.id).values.reduce(0, +) > cards.count { $0.side == .ours && $0.card.id == card.id }
        var new = TradeCard(card: SavedCard(card), side: ours ? .ours : .theirs, version: version ?? "", versionChosen: version != nil,
                            numberOnly: numberOnly, stamp: stamp, place: top)
        settle(&new)
        forgetRemovals()
        finished = nil
        // What was shown as done is over.
        if plan == nil { reviewing = false }
        change { cards.append(new) }
        changed = now()
        latestID = new.id
        scans += 1
        portfolio.prices.load([card.id], with: cards.map(\.card.id))
        return true
    }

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
        update(id) { card in
            card.version = version
            card.versionChosen = true
            // A chosen slab is of the version it was chosen in.
            if let grading = card.grading, card.conditionChosen,
               !free(for: card).contains(where: { $0.version == version && $0.copy.grading == grading }) {
                (card.grading, card.condition, card.conditionChosen) = (nil, "", false)
            }
        }
    }

    /// "" is a choice too. It is one of the copies that aren't graded.
    func setCondition(_ condition: String, of id: UUID) {
        // The version on the screen is what they meant.
        update(id) { $0.condition = condition; $0.grading = nil; $0.conditionChosen = true; $0.versionChosen = true }
    }

    /// One of our graded copies.
    func setGrading(_ grading: Grading, of id: UUID) {
        update(id) {
            guard $0.side == .ours else { return }
            $0.grading = grading
            $0.conditionChosen = true
            $0.versionChosen = true
        }
    }

    /// What our copies are graded that this card can mean, in its version. None on their side.
    func gradings(for id: UUID) -> [Grading] {
        guard let card = cards.first(where: { $0.id == id }), card.side == .ours else { return [] }
        let graded = free(for: card).filter { $0.version == card.version }.compactMap(\.copy.grading)
        return Set(graded).sorted(by: portfolio.gradings.isBefore)
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        guard !paused, let card = cards.first(where: { $0.id == id }) else { return false }
        take([card])
        return true
    }

    func clear() {
        guard !cards.isEmpty else { return }
        take(cards)
        closeReview()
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
        startUndoTime()
        return true
    }

    // MARK: Finishing

    /// Opens the overview. False without cards, and right after another change.
    @discardableResult
    func review() -> Bool {
        guard !paused, !cards.isEmpty else { return false }
        plan = TradePlan(cards: cards, entries: portfolio.entries, gradings: portfolio.gradings)
        planChanged = false
        reviewing = true
        changed = now()
        return true
    }

    /// The trade that was finished can still be undone.
    func closeReview() {
        plan = nil
        planChanged = false
        reviewing = false
    }

    /// The portfolio has never come and a card is missing: finishing would leave it in.
    var waiting: Bool { !portfolio.complete && (plan?.missing ?? 0) > 0 }

    /// Does what was shown, all of it or nothing. False, and nothing changed, if that isn't what it would do any more.
    @discardableResult
    func finish(_ shown: TradePlan) -> Bool {
        guard !paused, let plan, shown == plan, !waiting, !plan.changesNothing, !remake() else { return false }
        finishing = true
        let result = portfolio.finishTrade(cards, taking: plan.taking)
        finishing = false
        switch result {
        case .done(let trade):
            // The database has emptied the comparison already.
            cards = []
            forgetRemovals()
            opened = nil
            list = nil
            finished = Finished(plan: plan, trade: trade)
            self.plan = nil
            planChanged = false
            changed = now()
            return true
        case .changed:
            follow()
            planChanged = true
            changed = now()
            return false
        case .failed:
            return false
        }
    }

    /// Takes the last trade back: the portfolio and the comparison as they were. Never when there are cards of a new one.
    @discardableResult
    func undoFinished() -> Bool {
        guard !paused, let finished, cards.isEmpty else { return false }
        finishing = true
        let undone = portfolio.undoTrade(finished.trade)
        finishing = false
        guard undone else { return false }
        cards = finished.trade.cards.sorted { $0.place > $1.place }
        self.finished = nil
        closeReview()
        changed = now()
        follow()
        return true
    }

    /// Makes the plan anew from the portfolio as it is now. True if it became another one: a tap that was on its way then does nothing.
    @discardableResult
    private func remake() -> Bool {
        let new = TradePlan(cards: cards, entries: portfolio.entries, gradings: portfolio.gradings)
        guard new != plan else { return false }
        plan = new
        planChanged = true
        changed = now()
        return true
    }

    private func take(_ taken: [TradeCard]) {
        let ids = Set(taken.map(\.id))
        removals.append(taken)
        change { cards.removeAll { ids.contains($0.id) } }
        if let opened, ids.contains(opened) { self.opened = nil }
        changed = now()
        startUndoTime()
    }

    private func forgetRemovals() {
        removals = []
        startUndoTime()
    }

    /// Begins the time anew, or ends it when there is nothing to undo.
    private func startUndoTime() {
        undoTimer?.cancel()
        undoTimer = nil
        guard !removals.isEmpty else { return }
        undoTimer = Task { [weak self, sleep] in
            while (try? await sleep(Self.undoTime)) != nil, !Task.isCancelled {
                guard let self else { return }
                if undoStays() { continue }
                removals = []
                // The latest card's buttons take its place, maybe under a finger that was on its way to Undo.
                changed = now()
                return
            }
        }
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

    /// Our copies of the card that no other card means.
    private func free(for card: TradeCard) -> [(version: String, copy: PortfolioCopy)] {
        let taken = Set(cards.filter { $0.id != card.id && $0.side == .ours }.compactMap(\.copy))
        return portfolio.entries(of: card.card.id).flatMap { entry in
            entry.copies.filter { !taken.contains($0.id) }.map { (entry.version, $0) }
        }
    }

    /// Which copy is meant, on our side, and what the card counts as. What the user chose narrows it down.
    private func settle(_ card: inout TradeCard) {
        // What they have isn't known to be graded, and the condition of our slab says nothing about it.
        if card.side == .theirs, card.grading != nil { (card.grading, card.condition, card.conditionChosen) = (nil, "", false) }
        let version = card.versionChosen ? card.version : nil, condition = card.conditionChosen ? card.condition : nil
        let grading = card.conditionChosen ? card.grading : nil
        var meant: (version: String, copy: PortfolioCopy)?
        if card.side == .ours {
            var free = free(for: card).filter { each in
                guard (version ?? each.version) == each.version else { return false }
                if let grading { return each.copy.grading == grading }
                guard let condition else { return true }
                return each.copy.grading == nil && each.copy.condition == condition
            }
            // A slab is seldom traded by accident: only when there is nothing else.
            if grading == nil, free.contains(where: { $0.copy.grading == nil }) { free.removeAll { $0.copy.grading != nil } }
            free.sort { $0.copy.isNewer(than: $1.copy) }
            meant = Self.most(Self.most(free) { $0.version }) { Kind($0.copy) }.first
        }
        card.copy = meant?.copy.id
        card.version = meant?.version ?? version ?? card.card.versions.first ?? ""
        card.condition = meant?.copy.condition ?? condition ?? ""
        card.grading = meant.map(\.copy.grading) ?? grading
    }

    /// Copies that are as good as each other.
    private struct Kind: Hashable {
        let grading: Grading?
        let condition: String

        init(_ copy: PortfolioCopy) { (grading, condition) = (copy.grading, copy.grading == nil ? copy.condition : "") }
    }

    /// After the portfolio has changed.
    private func follow() {
        guard !finishing else { return }
        followCopies()
        if plan != nil { remake() }
    }

    /// Gives our cards the version, condition and grading that their copy in the portfolio has now, so that they are worth the same as there.
    /// They keep them if the copy goes.
    private func followCopies() {
        let ours = (cards + removals.joined()).filter { $0.side == .ours && $0.copy != nil }
        guard !ours.isEmpty else { return }
        let ids = Set(ours.map(\.card.id)), copies = Set(ours.compactMap(\.copy))
        var found: [String: (version: String, condition: String, grading: Grading?)] = [:]
        for entry in portfolio.entries where ids.contains(entry.card.id) {
            for copy in entry.copies where copies.contains(copy.id) { found[copy.id] = (entry.version, copy.condition, copy.grading) }
        }
        func current(_ card: TradeCard) -> TradeCard {
            guard card.side == .ours, let now = card.copy.flatMap({ found[$0] }) else { return card }
            var card = card
            (card.version, card.condition, card.grading) = now
            return card
        }
        let new = cards.map(current)
        if new != cards { change { cards = new } }
        removals = removals.map { $0.map(current) }
    }

    /// Those of the largest group, in their order. Of groups as large, the one that comes first.
    private static func most<T, Key: Hashable>(_ list: [T], by key: (T) -> Key) -> [T] {
        let counts = list.reduce(into: [Key: Int]()) { $0[key($1), default: 0] += 1 }
        let largest = counts.values.max()
        guard let best = list.first(where: { counts[key($0)] == largest }).map(key) else { return [] }
        return list.filter { key($0) == best }
    }

    // MARK: Reading

    private func rows(_ cards: [TradeCard]) -> [Comparison.Row] {
        cards.map {
            Comparison.Row(card: $0,
                           worth: portfolio.price(of: $0.card.id, version: $0.version, condition: $0.condition, grading: $0.grading)?.worth,
                           known: portfolio.prices[$0.card.id] != nil)
        }
    }

    func row(_ id: UUID) -> Comparison.Row? { rows(cards.filter { $0.id == id }).first }

    var comparison: Comparison {
        var comparison = Comparison()
        for row in rows(cards) {
            var half = comparison[row.card.side]
            half.rows.append(row)
            if let worth = row.worth {
                half.cents += worth.cents
                half.sources.formUnion(worth.sources)
            } else {
                half.unpriced += 1
            }
            if row.card.side == .ours { comparison.ours = half } else { comparison.theirs = half }
        }
        return comparison
    }
}
