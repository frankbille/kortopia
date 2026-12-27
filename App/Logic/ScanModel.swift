import CardScanner
import Foundation
import KortopiaKit
import Observation

/// The card on the result panel.
struct ScanResult: Equatable {
    let card: Card
    /// Recognised by the number only: there is no picture that confirms it.
    let numberOnly: Bool
    let version: String
    let prices: CardPrices?
    let owned: [String: Int]
    /// Copies added from this result, per version, so that they can be undone.
    let added: [String: Int]

    var ownedCount: Int { owned.values.reduce(0, +) }
    var addedCount: Int { added[version] ?? 0 }
}

/// One card scanned in this session.
struct RecentScan: Identifiable, Equatable {
    let id = UUID()
    let card: Card
    var version: String
}

/// What the scan screen shows, decided from the recogniser's updates.
@Observable
final class ScanModel {
    enum State: Equatable {
        case idle
        case looking
        case unknownSet(String)
        case found(ScanResult)
        case choose([Card])
        case failed(String)
    }

    /// Updates showing another card before the previous one is taken off the screen.
    static let otherUpdates = 2
    /// Updates without a card before the hint is shown again.
    static let goneUpdates = 5

    private enum Phase: Equatable {
        case idle, looking, unknownSet(String), found, choose([Card]), failed(String)
    }

    private struct Current {
        let card: Card
        let numberOnly: Bool
        var version: String
        var added: [String: Int] = [:]
        var stamp: String?
    }

    private var phase = Phase.idle
    private var current: Current?
    private(set) var recent: [RecentScan] = []
    /// Rises with every found card: for the haptic and the announcement.
    private(set) var foundCount = 0
    /// The choice that is looked at closely. Only while asking.
    private(set) var previewed: Card?
    /// Rises with every card added from the preview: for the haptic and the announcement.
    private(set) var chosenCount = 0

    @ObservationIgnored private var others = 0
    @ObservationIgnored private var absences = 0
    /// The user put the last result or the choices aside. The card may still be in view, and the recogniser doesn't report it again
    /// until it has been away: it is nothing to look at.
    @ObservationIgnored private var discarded = false
    @ObservationIgnored private var chooseStamp: String?
    let portfolio: Portfolio
    @ObservationIgnored private let log: ScanLog?
    @ObservationIgnored private let answered: (Card?) -> Void

    /// - Parameter answered: tells the recogniser which of the offered cards it was, nil if the user left without saying.
    ///   Either way it goes on scanning.
    init(portfolio: Portfolio, log: ScanLog? = nil, answered: @escaping (Card?) -> Void = { _ in }) {
        self.portfolio = portfolio
        self.log = log
        self.answered = answered
    }

    var state: State {
        switch phase {
        case .idle: return .idle
        case .looking: return .looking
        case .unknownSet(let number): return .unknownSet(number)
        case .choose(let cards): return .choose(cards)
        case .failed(let message): return .failed(message)
        case .found:
            guard let current else { return .idle }
            return .found(ScanResult(card: current.card, numberOnly: current.numberOnly, version: current.version,
                                     prices: portfolio.prices[current.card.id], owned: portfolio.owned(current.card.id),
                                     added: current.added))
        }
    }

    func receive(_ update: ScanUpdate) {
        // Nothing the camera sees changes the choices: the user leaves them.
        if case .choose = phase { return }
        if let message = update.failure {
            phase = .failed(message)
            return
        }
        // Frames are recognised again.
        if case .failed = phase { phase = .idle }
        switch update.event {
        case .accept(let card, let how):
            found(card, numberOnly: how == .numberOnly, stamp: update.stamp)
            foundCount += 1
        case .choose(let cards):
            others = 0
            discarded = false
            chooseStamp = update.stamp
            phase = .choose(cards)
        case .none, .abandoned:
            others = update.other ? others + 1 : 0
            let seen = update.present && (update.other || !discarded)
            absences = seen ? 0 : absences + 1
            let seeing = update.unknownNumber.map(Phase.unknownSet) ?? .looking
            switch phase {
            // A result stays when its card is gone, but not while another card is being held up:
            // nobody must add the previous one by mistake.
            case .found:
                if others >= Self.otherUpdates { phase = seeing }
            default:
                if seen { phase = seeing } else if absences >= Self.goneUpdates { phase = .idle }
            }
        }
    }

    private func found(_ card: Card, numberOnly: Bool, stamp: String?) {
        others = 0
        absences = 0
        discarded = false
        // The same card again right after keeps what was chosen and added.
        if current?.card.id == card.id {
            current?.stamp = stamp
        } else {
            current = Current(card: card, numberOnly: numberOnly, version: card.versions.first ?? "", stamp: stamp)
        }
        if recent.first?.card.id != card.id {
            recent.insert(RecentScan(card: card, version: current!.version), at: 0)
        } else {
            recent[0].version = current!.version
        }
        phase = .found
        showPrices(card)
    }

    /// The stored price at once, then a fresh one if it is old.
    private func showPrices(_ card: Card) {
        portfolio.prices.load([card.id])
        Task { await portfolio.prices.refresh([card.id], olderThan: PriceBook.scanAge) }
    }

    /// Looking at a choice doesn't choose it: that happens when it is added.
    func preview(_ card: Card) {
        guard case .choose(let cards) = phase, cards.contains(card) else { return }
        previewed = card
        showPrices(card)
    }

    func closePreview() { previewed = nil }

    /// The card in the preview is the one: it is saved and shown as the result. False if it was not saved; the preview then stays.
    @discardableResult
    func addPreviewed(version: String) -> Bool {
        guard let card = previewed, portfolio.add(card, version: version) != nil else { return false }
        answered(card)
        log?.picked(card, stamp: chooseStamp)
        previewed = nil
        found(card, numberOnly: false, stamp: chooseStamp)
        select(version: version)
        current?.added[version, default: 0] += 1
        chosenCount += 1
        return true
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

    /// The user says it is the wrong card. Copies already added from it are taken away again.
    func reject() {
        guard phase == .found, let current else { return }
        for (version, count) in current.added {
            for _ in 0..<count { portfolio.undoAdd(Portfolio.Addition(cardID: current.card.id, version: version)) }
        }
        log?.wrong(current.card, stamp: current.stamp)
        if recent.first?.card.id == current.card.id { recent.removeFirst() }
        self.current = nil
        phase = .looking
    }

    func select(version: String) {
        guard let current else { return }
        self.current?.version = version
        if recent.first?.card.id == current.card.id { recent[0].version = version }
    }

    /// False if the card was not saved.
    @discardableResult
    func add() -> Bool {
        guard phase == .found, let current, portfolio.add(current.card, version: current.version) != nil else { return false }
        self.current?.added[current.version, default: 0] += 1
        return true
    }

    func undo() {
        guard phase == .found, let current, (current.added[current.version] ?? 0) > 0,
              portfolio.undoAdd(Portfolio.Addition(cardID: current.card.id, version: current.version)) else { return }
        self.current?.added[current.version, default: 0] -= 1
    }
}
