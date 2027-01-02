import CardScanner
import Foundation
import KortopiaKit
import Observation

/// How many copies of a scanned card are owned, as told next to it.
enum Ownership: Equatable {
    /// None but what was added from this scan, which is told elsewhere.
    case none
    /// Nothing was added from this scan.
    case owned(Int)
    /// Some of them were added from this scan.
    case total(Int)
}

/// The card on the result panel.
struct ScanResult: Equatable {
    /// The scanned card it is in the list.
    let scan: UUID
    let card: Card
    /// Recognised by the number only: there is no picture that confirms it.
    let numberOnly: Bool
    let version: String
    let prices: CardPrices?
    let owned: [String: Int]
    /// Copies added from this scan, per version, so that they can be undone.
    let added: [String: Int]
    let ownership: Ownership
    /// Chosen by hand in the search: no scan is behind it, and "Wrong card" makes no sense.
    let byHand: Bool

    var ownedCount: Int { owned.values.reduce(0, +) }
    var addedCount: Int { added[version] ?? 0 }
}

/// One card scanned or chosen by hand in this session.
struct RecentScan: Identifiable, Equatable {
    let id = UUID()
    let card: Card
    var version: String
    /// Not removed from the list. A removed one is kept, so that it can come back in its place.
    var listed = true
    /// The saved frame of the latest time the scanner reported it.
    var stamp: String?
    /// The cards the scanner also considered then.
    var alike: [Card] = []
    /// The card the scanner said, when the user searched for this one instead.
    var insteadOf: String?
    /// Chosen by hand in the search, not scanned: no saved scan is behind it, and nothing is logged or sent.
    /// It is listed like a scanned card, marked by this.
    var byHand = false

    /// What a copy added from here says is right. Nothing, when the search has said it already, or no scan is behind it.
    var answer: String? { insteadOf == nil && !byHand ? stamp : nil }
}

/// A card that was said to be wrong, while the user searches for the one it was. It has what it takes to undo that exactly.
struct Rejection: Identifiable {
    let id = UUID()
    fileprivate let scan: RecentScan
    fileprivate let index: Int
    fileprivate let removals: [Set<UUID>]
    fileprivate let numberOnly: Bool
    fileprivate let taken: [Portfolio.Taken]
    /// What the scanner also considered, to choose among.
    let alike: [SavedCard]

    /// The wrong card.
    var card: Card { scan.card }
}

/// What the scan screen shows, decided from the recogniser's updates.
@Observable
final class ScanModel {
    enum State: Equatable {
        case idle
        case looking
        /// - Parameter coming: some cards are still being fetched, and it may be one of them.
        case unknownSet(String, coming: Bool)
        /// The card is written with this, and there is none like it that is.
        /// Nil when its text couldn't be read.
        /// - Parameter coming: cards in that language are still being fetched, or in any when it isn't known.
        case otherLanguage(CardScript?, coming: Bool)
        /// The same, but other cards have its picture. None of them is the card in the hand.
        case knownPicture(CardScript?, [Card])
        /// There are no cards to scan with yet.
        case fetching(KnownCards.Fetching)
        case found(ScanResult)
        case choose([Card])
        case failed(String)
    }

    /// Updates showing another card before the previous one is taken off the screen.
    static let otherUpdates = 2
    /// Updates without a card before the hint is shown again.
    static let goneUpdates = 5
    /// After adding or undoing, the same scan ignores taps this long: the second tap of a double tap would land on what
    /// replaced the button.
    static let pause: TimeInterval = 0.5

    /// A version of a scanned card, with the copies added of it.
    struct Line: Equatable, Identifiable {
        let version: String
        let added: Int
        var id: String { version }
    }

    private enum Phase: Equatable {
        case idle, looking, unknownSet(String), otherLanguage(CardScript), knownPicture(CardScript?, [Card]), found, choose([Card]), failed(String)
    }

    private struct Current {
        let scan: UUID
        let numberOnly: Bool
    }

    private var phase = Phase.idle
    private var current: Current?
    /// All cards scanned or chosen by hand and not said to be wrong, newest first.
    private var scans: [RecentScan] = []
    /// What was removed from the list, the latest last, so that it can be undone.
    private var removals: [Set<UUID>] = []
    /// Rises with every found card: for the haptic and the announcement.
    private(set) var foundCount = 0
    /// The card in the larger view: one of the choices, or the one that was found. It stays the same until the view closes.
    private(set) var previewed: Card?
    /// Rises with every copy added from the preview: for the haptic and the announcement.
    private(set) var chosenCount = 0
    /// While it is set, the user searches for the card it really was, and nothing else happens.
    private(set) var rejected: Rejection?
    /// While it is on, the search for a card by hand is open. Nothing is scanned behind it.
    var searching = false
    /// The card with the same picture that is looked at. Only looked at: it isn't the card in the hand.
    private(set) var closerLook: Card?

    @ObservationIgnored private var others = 0
    @ObservationIgnored private var absences = 0
    /// The cards chosen by hand outside a trade that haven't been away for goneUpdates frames since: any of them may be the one that is held.
    /// While there are any, a result is the last of them, and neither undecided frames nor a question about one of them replaces it.
    @ObservationIgnored private var chosenInView: Set<String> = []
    /// The user put the last result or the choices aside. The card may still be in view, and the recogniser doesn't report it again
    /// until it has been away: it is nothing to look at.
    @ObservationIgnored private var discarded = false
    /// The cards with the same picture that the user put away, while the card that they were shown for is still held up.
    @ObservationIgnored private var leftPicture: Set<String>?
    @ObservationIgnored private var chooseStamp: String?
    @ObservationIgnored private var chooseAlike: [Card] = []
    /// When each scan was last added to or undone.
    @ObservationIgnored private var changed: [UUID: Date] = [:]
    @ObservationIgnored private let now: () -> Date
    let portfolio: Portfolio
    /// What there is to scan with.
    let known: KnownCards
    /// While it is on, scanned cards go there instead of becoming a result.
    let trade: Trade
    @ObservationIgnored private let restart: () -> Void
    @ObservationIgnored private let log: ScanLog?
    @ObservationIgnored private let answered: (Card?) -> Void

    /// - Parameter answered: tells the recogniser which of the offered cards it was, nil if the user left without saying.
    ///   Either way it goes on scanning.
    /// - Parameter restart: tells the recogniser to report the card in view again.
    init(portfolio: Portfolio, trade: Trade? = nil, known: KnownCards = KnownCards(), log: ScanLog? = nil, answered: @escaping (Card?) -> Void = { _ in },
         restart: @escaping () -> Void = {}, now: @escaping () -> Date = Date.init) {
        self.trade = trade ?? Trade(portfolio: portfolio, now: now)
        self.known = known
        self.restart = restart
        self.now = now
        self.portfolio = portfolio
        self.log = log
        self.answered = answered
        if let log { portfolio.answers = ScanAnswers(log) }
    }

    var state: State {
        if let fetching = known.fetching {
            if case .failed = phase {} else { return .fetching(fetching) }
        }
        switch phase {
        case .idle: return .idle
        case .looking: return .looking
        case .unknownSet(let number): return .unknownSet(number, coming: !known.coming.isEmpty)
        case .otherLanguage(let script): return .otherLanguage(script, coming: coming(script))
        // The card itself may be on its way.
        case .knownPicture(let script, let cards): return coming(script) ? .otherLanguage(script, coming: true) : .knownPicture(script, cards)
        case .choose(let cards): return .choose(cards)
        case .failed(let message): return .failed(message)
        case .found:
            guard let current, let scan = scan(current.scan) else { return .idle }
            return .found(ScanResult(scan: scan.id, card: scan.card, numberOnly: current.numberOnly, version: scan.version,
                                     prices: portfolio.prices[scan.card.id], owned: portfolio.owned(scan.card.id),
                                     added: portfolio.added(from: scan.id), ownership: ownership(of: scan), byHand: scan.byHand))
        }
    }

    private func coming(_ script: CardScript?) -> Bool { known.coming.contains { script?.fits($0) != false } }

    private static func ids(_ cards: [Card]) -> Set<String> { Set(cards.map(\.id)) }

    /// A found card stays when its card is gone, and so do cards with the same picture, to be tapped without holding the phone still.
    private var stays: Bool {
        switch phase {
        case .found: true
        case .knownPicture(let script, _): !trade.isOn && !coming(script)
        default: false
        }
    }

    /// What the user may be about to tap something of.
    enum Offer: Equatable { case card(UUID), choices }

    /// Nil: nothing is offered. Another one for each scan.
    var offer: Offer? {
        if trade.isOn, let opened = trade.opened { return .card(opened) }
        return switch phase {
        case .found: current.map { .card($0.scan) }
        case .choose: .choices
        default: nil
        }
    }

    /// False if something was found that can't be shown now. It has to be reported again later.
    @discardableResult
    func receive(_ update: ScanUpdate) -> Bool {
        trade.look(present: update.present)
        // Nothing is added behind a card or a list that is being looked at.
        if trade.isOn, trade.covered {
            switch update.event {
            case .accept, .choose: return false
            case .none, .abandoned: return true
            }
        }
        // Nothing the camera sees changes the choices: the user leaves them.
        if case .choose = phase { return true }
        // Nor the result while it is looked at closely, while another is searched for, or while the search by hand is open.
        // Scanning has stopped by then, but the last frame can come in just after the tap.
        if previewed != nil || closerLook != nil || rejected != nil || searching {
            switch update.event {
            case .accept, .choose: return false
            case .none, .abandoned: return true
            }
        }
        if let message = update.failure {
            phase = .failed(message)
            return true
        }
        // Frames are recognised again.
        if case .failed = phase { phase = .idle }
        switch update.event {
        case .accept(let found, let how):
            leftPicture = nil
            // The card that the user searched for instead is still in the hand.
            if phase == .found, let current, scan(current.scan)?.insteadOf == found.id {
                others = 0
                return true
            }
            // A card chosen by hand is still in the hand: the scanner reporting it says nothing new, and must not turn it into a scan.
            if phase == .found, let current, let scan = scan(current.scan), scan.byHand, scan.card.id == found.id {
                others = 0
                return true
            }
            let card = portfolio.named(found)
            if trade.isOn {
                trade.scanned(card, numberOnly: how == .numberOnly, stamp: update.stamp)
                // It may still be in view, and is nothing to look at.
                becomeReady()
            } else {
                var scan = scan(for: card)
                (scan.stamp, scan.alike, scan.insteadOf) = (update.stamp, update.alike, nil)
                show(scan, numberOnly: how == .numberOnly)
                foundCount += 1
            }
        case .choose(let cards):
            // One of them never was away: it is that one still. In a trade the question is answered by itself only
            // for a card chosen by hand, or when the card it is about (the first, whose number was read) is the one
            // that is held: another version held up right after must be asked about, not answered away.
            let byHand = cards.first(where: { trade.isOn ? trade.chosenByHand($0) : phase == .found && chosenInView.contains($0.id) })
            let readHeld = trade.isOn && cards.first.map({ trade.holds($0) }) == true ? cards.first : nil
            // The question came with no number read and nothing reported before it: it is about the card in view
            // alone, and in a trade the one that is held may be anywhere among the choices, as on main.
            let heldHere = trade.isOn && update.questionStandsAlone ? cards.first(where: { trade.holds($0) }) : nil
            if let same = byHand ?? readHeld ?? heldHere {
                answered(same)
                return true
            }
            // A card chosen by hand that is still in view is not replaced by a question that leaves it out.
            if let chosen = update.alike.first(where: { trade.isOn ? trade.chosenByHand($0) : phase == .found && chosenInView.contains($0.id) }) {
                answered(chosen)
                return true
            }
            others = 0
            discarded = false
            leftPicture = nil
            chooseStamp = update.stamp
            chooseAlike = update.alike
            phase = .choose(cards.map(portfolio.named))
        case .none, .abandoned:
            see(update)
        }
        return true
    }

    /// A frame in which nothing was recognised.
    private func see(_ update: ScanUpdate) {
        let same = Set(update.samePicture.map(\.id))
        if let left = leftPicture {
            if !update.present {
                // It may be back in a moment.
                absences += 1
                if absences >= Self.goneUpdates { leftPicture = nil }
                return
            }
            if same == left {
                absences = 0
                return
            }
            leftPicture = nil
        }
        // The same card: the others stay as they are, so that none of them moves under a finger.
        if case .knownPicture(let script, let cards) = phase, update.present, same == Self.ids(cards) {
            // Its text may have become readable.
            if let foreign = update.foreign, foreign != script { phase = .knownPicture(foreign, cards) }
            others = 0
            absences = 0
            return
        }
        // A card chosen by hand is not taken away by frames the scanner is undecided about: they say nothing about it.
        // Once the card has been away, they count as another card again, exactly as for a scanned one.
        others = update.other && (phase != .found || chosenInView.isEmpty) ? others + 1 : 0
        let seen = update.present && (update.other || !discarded)
        absences = seen ? 0 : absences + 1
        // The card has been away: undecided frames count as another card from now on.
        if absences >= Self.goneUpdates { chosenInView = [] }
        let seeing = !update.samePicture.isEmpty ? Phase.knownPicture(update.foreign, update.samePicture.map(portfolio.named))
            : update.foreign.map(Phase.otherLanguage) ?? update.unknownNumber.map(Phase.unknownSet) ?? .looking
        if stays {
            // But not while another card is being held up: nobody must add the previous one by mistake.
            guard others >= Self.otherUpdates else { return }
            phase = seeing
        } else if seen {
            phase = seeing
        } else if absences >= Self.goneUpdates {
            phase = .idle
        }
        // Those counted so far were of the card that is shown now.
        if case .knownPicture = phase { others = 0 }
    }

    /// The scan a found card belongs to, as it is to be shown. Changes nothing: see `show`.
    private func scan(for card: Card) -> RecentScan {
        // The same card again right after keeps what was chosen and added. Not one chosen by hand: a scanner report makes a real scan.
        if let current, let scan = scan(current.scan), scan.card.id == card.id, !scan.byHand { return scan }
        // Also a discarded one, as long as nothing was added from it. Not one chosen by hand either: a scanner report is always
        // a real scan of its own, and never reuses or converts the choice's entry.
        if var scan = scans.first(where: { $0.listed && !$0.byHand }), scan.card.id == card.id, portfolio.added(from: scan.id).isEmpty {
            scan.version = card.versions.first ?? ""
            return scan
        }
        return RecentScan(card: card, version: card.versions.first ?? "")
    }

    private func show(_ scan: RecentScan, numberOnly: Bool) {
        others = 0
        absences = 0
        // A scanned card has taken the place of those chosen before it. Another choice hasn't.
        if scan.byHand { chosenInView.insert(scan.card.id) } else { chosenInView = [] }
        discarded = false
        if current?.scan != scan.id { current = Current(scan: scan.id, numberOnly: numberOnly) }
        list(scan)
        phase = .found
        portfolio.prices.load([scan.card.id])
    }

    /// Keeps a listed scan in its place. A new or removed one goes to the top, and then removing can no longer be undone.
    /// A card chosen by hand is listed like a scanned one, marked `byHand`: no scan is behind it.
    private func list(_ scan: RecentScan) {
        if let index = scans.firstIndex(where: { $0.id == scan.id }), scans[index].listed {
            scans[index] = scan
        } else {
            var scan = scan
            scan.listed = true
            scans.removeAll { $0.id == scan.id }
            scans.insert(scan, at: 0)
            removals = []
        }
    }

    /// Looking at a choice doesn't choose it: that happens when it is added.
    func preview(_ card: Card) {
        guard case .choose(let cards) = phase, cards.contains(card) else { return }
        previewed = card
        portfolio.prices.load([card.id])
    }

    func closePreview() { previewed = nil }

    /// A closer look at one of the cards with the same picture. It can't be added from there.
    func lookCloser(_ card: Card) {
        guard !trade.isOn, case .knownPicture(_, let cards) = state, cards.contains(card) else { return }
        closerLook = card
    }

    func closeCloserLook() { closerLook = nil }

    /// Back to scanning from the cards with the same picture. While that card is still held up, they aren't shown again.
    func leaveKnownPicture() {
        guard case .knownPicture(_, let cards) = phase else { return }
        closerLook = nil
        becomeReady()
        leftPicture = Self.ids(cards)
    }

    /// A closer look at the found card. Only that: the result behind it stays as it is.
    func previewFound() {
        guard phase == .found, let current, let scan = scan(current.scan) else { return }
        others = 0
        previewed = scan.card
    }

    /// Saves a copy of the card in the preview and shows it as the result: the found card has one more, and a choice was the one.
    /// False if it was not saved; the preview then stays.
    @discardableResult
    func addPreviewed(version: String) -> Bool {
        guard let card = previewed else { return false }
        if trade.isOn {
            // The first version is what it would be guessed to be, not a choice.
            trade.scanned(card, version: version == card.versions.first ?? "" ? nil : version, stamp: chooseStamp)
            answered(card)
            log?.picked(card, stamp: chooseStamp)
            previewed = nil
            becomeReady()
            chosenCount += 1
            return true
        }
        if phase == .found {
            guard let current, add(to: current.scan, version: version) else { return false }
            setVersion(version, of: current.scan)
            previewed = nil
            chosenCount += 1
            return true
        }
        var scan = scan(for: card)
        guard portfolio.add(card, version: version, scan: scan.id, stamp: chooseStamp) else { return false }
        scan.version = version
        (scan.stamp, scan.alike, scan.insteadOf) = (chooseStamp, chooseAlike.filter { $0.id != card.id }, nil)
        changed[scan.id] = now()
        answered(card)
        log?.picked(card, stamp: chooseStamp)
        previewed = nil
        show(scan, numberOnly: false)
        chosenCount += 1
        return true
    }

    /// Into trade mode or out of it. A card in view counts in the mode that is on.
    func setTrading(_ on: Bool) {
        guard on != trade.isOn else { return }
        changeMode { if on { trade.turnOn() } else { trade.turnOff() } }
    }

    /// Out of trade mode, and the trade is gone.
    func cancelTrade() {
        guard trade.isOn else { return }
        changeMode(trade.cancel)
    }

    private func changeMode(_ change: () -> Void) {
        leaveChoices()
        previewed = nil
        closerLook = nil
        leftPicture = nil
        current = nil
        rejected = nil
        searching = false
        change()
        others = 0
        absences = 0
        discarded = false
        // That the scanner doesn't work is said once, and stays.
        if case .failed = phase {} else { phase = .idle }
        restart()
    }

    /// Back to scanning without saying which card it was.
    func leaveChoices() {
        guard case .choose = phase else { return }
        previewed = nil
        becomeReady()
        answered(nil)
    }

    /// Back to scanning from a found card. That says nothing about whether it was the right one: what was added stays in the
    /// portfolio, and the card in the scanned cards.
    func discard() {
        guard phase == .found else { return }
        current = nil
        becomeReady()
    }

    private func becomeReady() {
        others = 0
        absences = 0
        discarded = true
        phase = .idle
    }

    /// The user says it is the wrong card. Copies added from this scan are taken away again, and `rejected` asks which card it was.
    /// Not for a card chosen by hand: no scan is behind it.
    func reject() {
        guard phase == .found, let current, let index = scans.firstIndex(where: { $0.id == current.scan }), !scans[index].byHand else { return }
        let scan = scans[index]
        // What can't be saved stays, and so does the card.
        guard let taken = portfolio.takeBack(scan: scan.id) else { return }
        previewed = nil
        log?.wrong(scan.card, stamp: scan.stamp)
        let alike = scan.alike.map { SavedCard(portfolio.named($0)) }.filter { $0.id != scan.card.id }
        rejected = Rejection(scan: scan, index: index, removals: removals, numberOnly: current.numberOnly, taken: taken, alike: alike)
        scans.remove(at: index)
        removals = removals.map { $0.subtracting([scan.id]) }.filter { !$0.isEmpty }
        self.current = nil
        phase = .looking
        changed[scan.id] = now()
    }

    /// The card it really was. It becomes the result, as if it had been found.
    func correct(_ saved: SavedCard) {
        guard let rejected else { return }
        let wrong = rejected.scan
        if saved.id == wrong.card.id { return keepRejected() }
        let card = Card(saved)
        if let stamp = wrong.stamp { log?.corrected(card, stamp: stamp) }
        let scan = RecentScan(card: card, version: card.versions.first ?? "", stamp: wrong.stamp,
                              alike: (wrong.alike + [wrong.card]).filter { $0.id != card.id }, insteadOf: wrong.card.id)
        self.rejected = nil
        show(scan, numberOnly: false)
        changed[scan.id] = now()
        foundCount += 1
    }

    /// Nobody knows which card it was: it stays wrong.
    func skipRejected() { rejected = nil }

    /// A card chosen by hand in the search. It becomes the result, as if it had been scanned, but no scan is behind it: nothing is
    /// logged or sent, it is listed among the scanned cards marked as chosen by hand, and "Wrong card" isn't offered. In trade mode
    /// it goes to the side a scan would be guessed to, with no saved scan behind it either.
    func pickByHand(_ saved: SavedCard) {
        guard rejected == nil else { return }
        searching = false
        let card = Card(saved)
        leaveChoices()
        previewed = nil
        closerLook = nil
        if trade.isOn {
            _ = trade.chosen(card)
            becomeReady()
            return
        }
        var scan = RecentScan(card: card, version: card.versions.first ?? "")
        scan.byHand = true
        show(scan, numberOnly: false)
        changed[scan.id] = now()
        foundCount += 1
    }

    /// "Wrong card" was tapped by mistake: everything as before. If the copies can't be saved, the question stays, to try again.
    func keepRejected() {
        guard let rejected else { return }
        let scan = rejected.scan
        guard portfolio.putBack(rejected.taken, card: scan.card, scan: scan.id) else { return }
        // Copies that were added from this saved scan have confirmed it again.
        if let stamp = scan.stamp, !rejected.taken.contains(where: { $0.stamp == stamp }) {
            if scan.insteadOf == nil { log?.undone(stamp: stamp) } else { log?.corrected(scan.card, stamp: stamp) }
        }
        scans.insert(scan, at: min(rejected.index, scans.count))
        removals = rejected.removals
        current = Current(scan: scan.id, numberOnly: rejected.numberOnly)
        others = 0
        absences = 0
        discarded = false
        phase = .found
        changed[scan.id] = now()
        self.rejected = nil
    }

    func select(version: String) {
        // Not for a choice: it isn't the card that was found before.
        if phase == .found, let current { setVersion(version, of: current.scan) }
    }

    /// False if the card was not saved.
    @discardableResult
    func add() -> Bool {
        guard phase == .found, let current, let scan = scan(current.scan) else { return false }
        return add(to: scan.id, version: scan.version)
    }

    @discardableResult
    func undo() -> Bool {
        guard phase == .found, let current, let scan = scan(current.scan) else { return false }
        return undo(from: scan.id, version: scan.version)
    }

    // MARK: The scanned cards

    var recent: [RecentScan] { scans.filter(\.listed) }

    /// Adds a copy from a scan. False if it was not saved, or right after the last change.
    @discardableResult
    func add(to id: UUID, version: String) -> Bool {
        guard let scan = scan(id), !paused(id), portfolio.add(scan.card, version: version, scan: id, stamp: scan.answer) else { return false }
        changed[id] = now()
        // Removed from the list and then added on the panel: what was added must show.
        list(scan)
        return true
    }

    @discardableResult
    func undo(from id: UUID, version: String) -> Bool {
        guard !paused(id), portfolio.undo(scan: id, version: version) else { return false }
        changed[id] = now()
        // With nothing left, the version that was undone stays shown.
        if portfolio.added(from: id).isEmpty { setVersion(version, of: id) }
        return true
    }

    /// The versions added from a scan, in the card's order; else the version it has.
    func lines(_ scan: RecentScan) -> [Line] {
        let added = portfolio.added(from: scan.id), order = scan.card.versions
        if added.isEmpty { return [Line(version: scan.version, added: 0)] }
        return added.map { Line(version: $0.key, added: $0.value) }.sorted {
            (order.firstIndex(of: $0.version) ?? order.count, $0.version) < (order.firstIndex(of: $1.version) ?? order.count, $1.version)
        }
    }

    func ownership(of scan: RecentScan) -> Ownership {
        let total = portfolio.owned(scan.card.id).values.reduce(0, +)
        let added = portfolio.added(from: scan.id).values.reduce(0, +)
        if total <= added { return .none }
        return added == 0 ? .owned(total) : .total(total)
    }

    /// Listed scans with something added, also one chosen by hand: the list is only hygiene, nothing is sent.
    var addedScans: Int { addedIDs.count }

    private var addedIDs: Set<UUID> {
        let added = Set(portfolio.additions.map(\.scan))
        return Set(scans.lazy.filter { $0.listed && added.contains($0.id) }.map(\.id))
    }

    /// Removing from the list changes neither the portfolio nor the result on the panel.
    func remove(_ ids: Set<UUID>) {
        let removed = Set(scans.lazy.filter { $0.listed && ids.contains($0.id) }.map(\.id))
        guard !removed.isEmpty else { return }
        for index in scans.indices where removed.contains(scans[index].id) { scans[index].listed = false }
        removals.append(removed)
    }

    func removeAdded() { remove(addedIDs) }
    func removeAll() { remove(Set(scans.map(\.id))) }

    /// The number of cards in the latest removal, while it can be undone.
    var lastRemoval: Int? { removals.last?.count }

    func undoRemoval() {
        guard let ids = removals.popLast() else { return }
        for index in scans.indices where ids.contains(scans[index].id) { scans[index].listed = true }
    }

    private func scan(_ id: UUID) -> RecentScan? { scans.first { $0.id == id } }

    private func setVersion(_ version: String, of id: UUID) {
        if let index = scans.firstIndex(where: { $0.id == id }) { scans[index].version = version }
    }

    private func paused(_ id: UUID) -> Bool {
        // Not after the clock was set back: that would last until it has caught up.
        changed[id].map { (0..<Self.pause).contains(now().timeIntervalSince($0)) } ?? false
    }
}
