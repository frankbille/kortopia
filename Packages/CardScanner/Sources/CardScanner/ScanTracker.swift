import Foundation

/// Turns a stream of per-frame results into decisions. Same code in the app and in `cardtool scan`.
public struct ScanTracker: Sendable {
    public enum Match: String, Codable, Sendable {
        case number, artwork, numberOnly
    }

    public enum Event: Sendable, Equatable {
        case none
        case accept(Card, how: Match)
        /// Same artwork in several sets and the number stays unreadable: ask.
        case choose([Card])
        /// A card was in view for a while, was never decided and is now gone. For logging.
        case abandoned
    }

    // Tuned on synthetic frames in the prototype.
    static let minSimilarity: Float = 0.70, minMargin: Float = 0.05
    static let artFrames = 4, chooseFrames = 12, goneFrames = 5, stampFrames = 2, scriptFrames = 2
    static let presentSimilarity: Float = 0.60
    static let abandonedFrames = 8
    static let choices = 12

    private var attemptStart: Double?
    private var attemptFrames = 0
    /// How often each number has been read on the card in view.
    public private(set) var numbersSeen: [String: Int] = [:]
    /// A card is in view.
    public private(set) var present = false
    /// Nothing decided yet about the card in view.
    public var undecided: Bool { settled.isEmpty }
    /// The latest frame clearly showed a card other than those already reported.
    public private(set) var showsOther = false

    /// What the text on the card in view is written with, once it was read the same way often enough. It takes time to read.
    public var script: CardScript? {
        let clear = scripts.filter { $0.key != .chinese }
        return clear.count == 1 ? clear.first { $0.value >= Self.scriptFrames }?.key : nil
    }
    private var scripts: [CardScript: Int] = [:]

    /// What the card in view is written with, when it isn't there in a language that is written so. Read the same way often enough, like `script`.
    public private(set) var foreign: CardScript?
    private var foreignScripts: [CardScript: Int] = [:]
    /// With `foreign`: cards in other languages with the same picture, the most alike first. They stay the same while the card is in view.
    public private(set) var samePicture: [Card] = []

    private var streak = 0, tieStreak = 0
    private var streakCard: String?
    /// Frames of the card in view that showed the stamp, and the cards it could be in the latest of them.
    private var stamps = 0
    private var stampedIDs: Set<String> = []
    private var accepted: Card?
    private var settled: Set<String> = []
    private var absent = 0

    public init() {}

    /// A number read twice whose set size no indexed set has: the card is from a set that isn't there.
    public func unknownNumber(setSizes: Set<Int>) -> String? {
        numbersSeen.first { n in
            n.value >= 2 && (n.key.split(separator: "/").last.flatMap { Int($0) }).map { !setSizes.contains($0) } == true
        }?.key
    }

    /// - Parameters:
    ///   - numberOnly: `CardIndex.numberOnly`.
    ///   - now: milliseconds, e.g. `CardRecognizer.now()`.
    public mutating func feed(_ r: FrameResult, numberOnly: [String: Card], now: Double) -> Event {
        showsOther = false
        if r.foreign {
            // There is a card, and it is none of those we know. What it looks like says nothing then.
            present = true
            absent = 0
            attemptFrames += 1
            (streak, tieStreak) = (0, 0)
            if let script = r.script { foreignScripts[script, default: 0] += 1 }
            // Not when it was read as two things about as often.
            let read = foreignScripts.max { $0.value < $1.value }
            foreign = read.flatMap { most in most.value >= Self.scriptFrames && foreignScripts.allSatisfy { $0.key == most.key || $0.value * 3 <= most.value } ? most.key : nil }
            if let foreign {
                let same = r.samePicture.map(\.card)
                if !same.isEmpty, Set(samePicture.map(\.id)).isDisjoint(with: same.map(\.id)) { samePicture = Array(same.prefix(Self.choices)) }
                // Another card than the one that was reported, which isn't in the hand any more.
                if let accepted, !foreign.fits(accepted.language) { showsOther = true }
            }
            return .none
        }
        if r.script != nil || r.confirmed != nil { (foreign, foreignScripts, samePicture) = (nil, [:], []) }
        guard let top = r.candidates.first else { return .none }
        present = top.similarity >= Self.presentSimilarity || r.confirmed != nil
        guard present else {
            absent += 1
            var event = Event.none
            if absent >= Self.goneFrames {
                if attemptFrames >= Self.abandonedFrames { event = .abandoned }
                restart(); accepted = nil; settled = []
            }
            return event
        }
        absent = 0
        let ties = r.candidates.filter { $0.similarity > top.similarity - Self.minMargin }.map(\.card)

        // Everything that could be what is in view: the close matches, and the cards with the same artwork.
        let alike = (ties + r.sharing + r.otherLanguages).map(\.id)
        // Stamps only add up for one and the same card, and a frame that leans on them must show one itself: another card
        // can take its place without an empty frame in between.
        if r.stamped {
            let ids = Set(alike + (r.confirmed.map { [$0.id] } ?? []))
            stamps = ids.isDisjoint(with: stampedIDs) ? 1 : stamps + 1
            stampedIDs = ids
        }
        let stampSeen = r.stamped && stamps >= Self.stampFrames

        if let card = r.confirmed {
            if card.id == accepted?.id { restart(); settled.formUnion(alike); return .none }
            // A reprint has the same artwork and the same number as the original: only its stamp or the user can tell.
            var twins = unique([card] + (ties + r.sharing).filter { $0.printed == card.printed })
            // A stamp seen often enough rules out the cards without one. Not seeing it rules out nothing.
            if r.stamped, twins.contains(where: \.stamped), !twins.allSatisfy(\.stamped), !twins.allSatisfy({ settled.contains($0.id) }) {
                if !stampSeen {
                    attemptStart = attemptStart ?? now
                    attemptFrames += 1
                    return .none
                }
                twins.removeAll { !$0.stamped }
            }
            let card = twins.count == 1 ? twins[0] : card
            if twins.count > 1 {
                if twins.allSatisfy({ settled.contains($0.id) }) { restart(); return .none }
                accepted = nil
                settled = Set(alike + [card.id])
                restart()
                return .choose(twins)
            }
            return accept(card, .number, alike, now)
        }
        // The same card in another language, held up right after: the text says so, although the artwork and perhaps the number are the same.
        let otherLanguage = accepted.flatMap { a in r.script.map { !$0.fits(a.language) } } ?? false
        if !otherLanguage, settled.contains(top.card.id) || (accepted?.printed).map(r.printed.contains) == true {
            restart()  // still the card we already reported
            return .none
        }

        if attemptStart == nil { attemptStart = now }
        attemptFrames += 1
        let strong = top.similarity >= Self.minSimilarity
        showsOther = strong && (otherLanguage || settled.isDisjoint(with: ties.map(\.id)))
        if strong && top.card.id != streakCard && !ties.contains(where: { $0.id == streakCard }) {
            streak = 0; tieStreak = 0; numbersSeen = [:]; scripts = [:]  // a different card: drop what was read on the previous one
        }
        if let script = r.script { scripts[script, default: 0] += 1 }
        for n in r.printed { numbersSeen[n, default: 0] += 1 }

        let clear = strong && r.margin >= Self.minMargin && !r.severalLanguages && !r.outdone
        // Promos and energies without artwork. One misread digit is another valid card and there is no picture
        // to catch it, so: same reading three times, no close rival reading, and no artwork that clearly matches.
        let reads = numbersSeen.sorted { $0.value > $1.value }
        if !clear, r.script ?? .latin == .latin, let best = reads.first, best.value >= 3, reads.count < 2 || best.value >= 3 * reads[1].value,
           let card = numberOnly[best.key] {
            return accept(card, .numberOnly, alike, now)
        }
        // Artwork that another card has too never says which card it is.
        let onlyOne = r.sharing.isEmpty && !top.card.reprinted
        streak = clear ? (top.card.id == streakCard ? streak + 1 : 1) : 0
        let numbered = r.severalLanguages && top.card.printed.map(r.printed.contains) == true
        tieStreak = (strong || numbered) && !r.outdone && !(clear && onlyOne) ? tieStreak + 1 : 0
        if strong { streakCard = top.card.id }
        // The same number was read twice and it is not this card's: don't trust the artwork alone.
        // A promo code counts at once: promos often reuse the artwork of a normal card.
        let code = top.card.printed?.split(separator: " ").first
        let contradicted = numbersSeen.contains { n in
            // A card whose own number can't be read prints no "12/198" either.
            guard top.card.printed != nil else { return n.value >= 2 && n.key.contains("/") }
            return n.value >= 2 || (n.key.contains(" ") && n.key.split(separator: " ").first != code)
        }
        guard !contradicted || numbered else { return .none }
        if streak >= Self.artFrames && onlyOne { return accept(top.card, .artwork, alike, now) }
        var offered = unique((numbered ? r.candidates.map(\.card) : ties) + r.sharing)
        if stampSeen {
            let stamped = offered.filter(\.stamped)
            // One stamped card is left, and it is the best match or has its artwork.
            if strong, stamped.count == 1, stamped[0] == top.card || r.sharing.contains(stamped[0]) {
                return accept(stamped[0], .artwork, alike, now)
            }
            if stamped.count > 1 { offered = stamped }
        }
        if tieStreak >= Self.chooseFrames {
            settled = Set(alike)
            restart()
            return .choose(Array(offered.prefix(Self.choices)))
        }
        return .none
    }

    /// The user picked one of the offered cards.
    public mutating func picked(_ card: Card) {
        accepted = card
        settled.insert(card.id)
    }

    private func unique(_ cards: [Card]) -> [Card] {
        var seen: Set<String> = []
        return cards.filter { seen.insert($0.id).inserted }
    }

    private mutating func accept(_ card: Card, _ how: Match, _ alike: [String], _ now: Double) -> Event {
        accepted = card
        settled = Set(alike + [card.id])
        lastAttempt = (now - (attemptStart ?? now), max(attemptFrames, 1))
        restart()
        return .accept(card, how: how)
    }

    /// Duration and frame count of the attempt that led to the latest accept.
    public private(set) var lastAttempt: (ms: Double, frames: Int) = (0, 1)

    private mutating func restart() {
        attemptStart = nil; attemptFrames = 0; streak = 0; tieStreak = 0; streakCard = nil; numbersSeen = [:]; scripts = [:]; stamps = 0; stampedIDs = []
        foreign = nil; foreignScripts = [:]; samePicture = []
    }
}
