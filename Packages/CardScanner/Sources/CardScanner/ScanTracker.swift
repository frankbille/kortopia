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
    /// When cards with nearly the same picture have numbers that are easily mixed up, they are asked about once the
    /// number was read this many frames (or the card has been in view for `chooseFrames` frames).
    static let versionFrames = 2
    /// For the number to decide between rivals, the read card must also be this far ahead of every rival in the
    /// picture. Measured on two rounds of 200 and 150 Gem Pack scans with the full data: 0 wrong; without it,
    /// single-digit misreads on the 300 px folder pictures decide wrongly.
    static let versionMargin: Float = 0.02
    static let artFrames = 4, chooseFrames = 12, goneFrames = 5, stampFrames = 2, scriptFrames = 2, otherNumberFrames = 3
    static let presentSimilarity: Float = 0.60
    static let abandonedFrames = 8
    static let choices = 12

    private var attemptStart: Double?
    private var attemptFrames = 0
    /// How often each number has been read on the card in view.
    public private(set) var numbersSeen: [String: Int] = [:]
    /// The numbers read with four digits before the line, as Gem Packs print them. Their digits after the line say
    /// nothing about a set size, so no message about a set that isn't there is shown for them.
    private var gemPackSeen: Set<String> = []
    /// The cards whose printed number was read, as the latest frames that read one found them. Remembered so that a
    /// number read early and then lost still ends in a question, with the read card first.
    private var readCardsSeen: [Candidate] = []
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
    /// Cards with the same picture as the one in view, which isn't there itself: not in the language it is written in (`foreign`), or not with its
    /// number. The most alike first. They stay the same while the card is in view.
    public private(set) var samePicture: [Card] = []
    private var foreignFrames = 0, foreignScripts: [CardScript: Int] = [:], otherNumbers: [String: Int] = [:]

    private var streak = 0, tieStreak = 0
    private var streakCard: String?
    /// Frames of the card in view that showed the stamp, and the cards it could be in the latest of them.
    private var stamps = 0
    private var stampedIDs: Set<String> = []
    // The card accepted or picked by the user. Nil after a question.
    private var accepted: Card?
    /// The latest question: the card in view it was about and the cards it offered. A question does not come
    /// back while the same card is in view with the same number read.
    private var asked: (inView: Card, choices: [Card])?
    private var settled: Set<String> = []
    /// Whether the latest question came with no number read and no card accepted, chosen or asked about before
    /// it: it is about the card in view alone, and the app may answer it itself, e.g. in a trade with the card
    /// that is held, wherever it is among the choices.
    public private(set) var questionStandsAlone = false
    private var absent = 0

    public init() {}

    /// A number read twice whose set size no indexed set has: the card is from a set that isn't there.
    /// A number without a line says nothing about a set size, and neither do the digits after the line on a number
    /// read with four digits before it: Gem Packs print no set size there, so those digits vary from card to card.
    public func unknownNumber(setSizes: Set<Int>) -> String? {
        numbersSeen.first { n in
            guard n.value >= 2 else { return false }
            let parts = n.key.split(separator: "/", maxSplits: 1)
            guard parts.count == 2, !gemPackSeen.contains(n.key) else { return false }
            return (Int(parts[1]).map { !setSizes.contains($0) }) == true
        }?.key
    }

    /// - Parameters:
    ///   - numberOnly: `CardIndex.numberOnly`.
    ///   - setSizes: `CardIndex.setSizes`, to know when a message about a number from a set that isn't there is shown instead.
    ///   - now: milliseconds, e.g. `CardRecognizer.now()`.
    public mutating func feed(_ r: FrameResult, numberOnly: [String: Card], setSizes: Set<Int>, now: Double) -> Event {
        showsOther = false
        if r.foreign || r.outdone { return unknown(r, numberOnly, now) }
        if let card = r.confirmed ?? r.candidates.first?.card, r.script == nil || r.script == .chinese {
            // Too little was read this time to say anything else than before: it is still the card that isn't there. Not when even the best match is
            // too little alike to be a card in view: the empty table is always most like some card.
            let inView = (r.candidates.first?.similarity ?? 0) >= Self.presentSimilarity
            let same = inView && samePicture.contains { $0.id == card.id }, ruledOut = foreignScripts.keys.contains { $0 != .chinese && !$0.fits(card.language) }
            if r.confirmed == nil ? foreign != nil && same : ruledOut && r.script == .chinese {
                attemptFrames += 1
                present = true
                absent = 0
                return .none
            }
        } else if r.script != nil {
            forgetUnknown()
        }
        if r.confirmed != nil { forgetUnknown() }
        guard let top = r.candidates.first else { return .none }
        present = top.similarity >= Self.presentSimilarity || r.confirmed != nil
        guard present else {
            absent += 1
            var event = Event.none
            if absent >= Self.goneFrames {
                if attemptFrames >= Self.abandonedFrames {
                    event = .abandoned
                    endAttempt(now)
                }
                restart(); accepted = nil; asked = nil; settled = []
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
        let strong = top.similarity >= Self.minSimilarity

        // A different card in view: drop what was read on the previous one, and count this one's frames from zero.
        // The picture may fluctuate between cards with the same artwork, so only a clear change of the best match says
        // that the card changed; the counts are kept while it may still be the same card, so that a number read in
        // one frame is not forgotten by the next.
        if strong && top.card.id != streakCard && !ties.contains(where: { $0.id == streakCard }) {
            streak = 0; tieStreak = 0; numbersSeen = [:]; scripts = [:]; otherNumbers = [:]; samePicture = []
            attemptStart = nil; attemptFrames = 0; readCardsSeen = []; gemPackSeen = []
        }
        if strong { streakCard = top.card.id }
        // What was read on this card is remembered, so that a number read early and then lost still asks about it.
        if !r.readCards.isEmpty { readCardsSeen = unique(r.readCards + readCardsSeen) }
        for n in r.gemPackPrinted { gemPackSeen.insert(n) }

        if let card = r.confirmed {
            // A number read on a card already reported, other than the one read now, says that the earlier card
            // may still be in view: what was counted before it starts again from zero.
            if r.printed.contains(where: { n in reported.contains { $0.id != card.id && $0.printed == n } }) { numbersSeen = [:] }
            if card.id == accepted?.id { settled.formUnion(alike); numbersSeen = [:]; return .none }
            var card = card
            let samePicture = ties + r.sharing
            // A reprint has the same artwork and the same number as the original: only its stamp or the user can tell.
            let reprints = samePicture.filter { $0.id != card.id && $0.printed == card.printed }
            if !reprints.isEmpty {
                var twins = unique([card] + reprints)
                // A stamp seen often enough rules out the cards without one. Not seeing it rules out nothing.
                if r.stamped, twins.contains(where: \.stamped), !twins.allSatisfy(\.stamped), !twins.allSatisfy({ settled.contains($0.id) }) {
                    if !stampSeen {
                        attemptStart = attemptStart ?? now
                        attemptFrames += 1
                        return .none
                    }
                    twins.removeAll { !$0.stamped }
                }
                if twins.count > 1 {
                    // The rivals are among the choices too: a misread number may have hidden the reprint behind them.
                    // The number is the same for all of them, so once they were offered or one was accepted or
                    // picked, the frames that still read it say nothing new.
                    let choices = unique(twins + rivals(of: card, in: samePicture, sharing: r.sharing, read: r.printed, gemPack: r.gemPackPrinted))
                    if choices.allSatisfy({ settled.contains($0.id) }) { return .none }
                    return ask(choices, alike, top.card, r.confirmed, ties, r, numberRead: true, now)
                }
                card = twins[0]  // the stamp decided
            }
            // Rivals: cards with the same picture whose number could be taken for a number read on the card.
            // Only the number tells them apart, and a misread digit must never decide between them, so they are
            // asked about, soon, with the read card first, and only once for the card in view. When the number was
            // read with four digits before the line (Gem Packs), any card with the same picture counts as a rival,
            // and the best match too whenever its number differs: a number misread in two digits must not accept
            // another pack's card at once, and the question must not leave out the best match.
            var rivals = rivals(of: card, in: samePicture, sharing: r.sharing, read: r.printed, gemPack: r.gemPackPrinted)
            if card.printed.map(r.gemPackPrinted.contains) == true, top.card.id != card.id,
               top.card.printed.map({ $0 != card.printed }) == true, !rivals.contains(where: { $0.id == top.card.id }) {
                rivals.insert(top.card, at: 0)
            }
            if !rivals.isEmpty {
                func seen(_ printed: String?) -> Int {
                    guard let printed else { return 0 }
                    return numbersSeen[printed, default: 0] + (r.printed.contains(printed) ? 1 : 0)
                }
                let mine = seen(card.printed)
                let choices = unique([card] + rivals)
                // The number decides only when the picture agrees too: the read card this far ahead of every rival.
                // A rival outside the candidates is behind the read card; the read card outside them is never accepted.
                let confirmedSim = r.candidates.first { $0.card.id == card.id }?.similarity ?? 0
                let bestRival = rivals.compactMap { rival in r.candidates.first { $0.card.id == rival.id }?.similarity }.max() ?? 0
                let othersRead = rivals.contains { seen($0.printed) > 0 }
                if confirmedSim - bestRival >= Self.versionMargin && mine >= Self.versionFrames && !othersRead {
                    return accept(card, .number, alike, now)
                }
                // Not decided yet: count what was read, so that another version held up right after can meet the
                // rule above. The question comes when the rule says so, and `ask` keeps it from coming back for a
                // card that was already asked about or accepted.
                attemptStart = attemptStart ?? now
                attemptFrames += 1
                for n in r.printed { numbersSeen[n, default: 0] += 1 }
                if mine >= Self.versionFrames || attemptFrames >= Self.chooseFrames {
                    return ask(choices, alike, top.card, r.confirmed, ties, r, numberRead: true, now)
                }
                return .none
            }
            // The plain accept, when no rival holds the number back: the same test as the asking, so that one
            // misread frame does not replace a card that was accepted, chosen or asked about. What this frame
            // read is counted first, so that a number read clearly, frame after frame, can say that another
            // card is in view.
            for n in r.printed { numbersSeen[n, default: 0] += 1 }
            guard anotherCardInView(top.card, card, ties, r) else { return .none }
            return accept(card, .number, alike, now)
        }
        // The same card in another language, held up right after: the text says so, although the artwork and perhaps the number are the same.
        let otherLanguage = accepted.flatMap { a in r.script.map { !$0.fits(a.language) } } ?? false
        if !otherLanguage, settled.contains(top.card.id) || (accepted?.printed).map(r.printed.contains) == true {
            return .none  // still the card we already reported; what was read is kept, so that counts add up
        }

        if attemptStart == nil { attemptStart = now }
        attemptFrames += 1
        showsOther = strong && (otherLanguage || settled.isDisjoint(with: ties.map(\.id)))
        if let script = r.script { scripts[script, default: 0] += 1 }
        for n in r.printed { numbersSeen[n, default: 0] += 1 }
        if let number = r.otherNumber {
            otherNumbers[number, default: 0] += 1
            if Self.surest(otherNumbers, Self.otherNumberFrames) == number { show(r.samePicture) }
        }

        let clear = strong && r.margin >= Self.minMargin && !r.severalLanguages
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
        tieStreak = (strong || numbered) && !(clear && onlyOne) ? tieStreak + 1 : 0
        // The same number was read twice and it is not this card's: don't trust the artwork alone.
        // A promo code counts at once: promos often reuse the artwork of a normal card.
        let code = top.card.printed?.split(separator: " ").first
        let contradicted = numbersSeen.contains { n in
            // A card whose own number can't be read prints no "12/198" either.
            guard top.card.printed != nil else { return n.value >= 2 && n.key.contains("/") }
            return n.value >= 2 || (n.key.contains(" ") && n.key.split(separator: " ").first != code)
        }
        if contradicted && !numbered {
            // Don't accept on the artwork alone, but never stay silent either, when the card is one we have: after
            // a few frames, ask, with the card whose number was read first, then the cards the picture points to.
            // The read cards are the ones the frames remembered, also when the number was read early and then lost.
            // When no card in the data has the read number there is no question with only wrong cards: what main
            // says then stands (the message about a set that isn't here, when the number shows it, else nothing).
            let read = unique(readCardsSeen.map(\.card))
            guard !read.isEmpty, attemptFrames >= Self.chooseFrames, foreign == nil, samePicture.isEmpty,
                  unknownNumber(setSizes: setSizes) == nil else { return .none }
            let choices = unique(read + ties + r.sharing)
            return ask(Array(choices.prefix(Self.choices)), alike, top.card, nil, ties, r, numberRead: true, now)
        }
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
            return ask(Array(offered.prefix(Self.choices)), alike, top.card, nil, ties, r, numberRead: numbered, now)
        }
        return .none
    }

    /// A frame with a card that isn't there in the language it is written in.
    private mutating func unknown(_ r: FrameResult, _ numberOnly: [String: Card], _ now: Double) -> Event {
        present = true
        absent = 0
        let looks = Set((r.samePicture.map(\.card) + r.otherLanguages).map(\.id))
        if let accepted, r.script?.fits(accepted.language) != false, !settled.isDisjoint(with: looks) {
            restart()  // the card we already reported, whose number wasn't read this time
            return .none
        }
        showsOther = !settled.isEmpty
        if !samePicture.isEmpty, !r.samePicture.isEmpty, Set(samePicture.map(\.id)).isDisjoint(with: r.samePicture.map(\.card.id)) {
            forgetUnknown()  // a different card
            numbersSeen = [:]
        }
        if attemptStart == nil { attemptStart = now }
        attemptFrames += 1
        (streak, tieStreak) = (0, 0)
        foreignFrames += 1
        for n in r.printed { numbersSeen[n, default: 0] += 1 }
        for n in r.gemPackPrinted { gemPackSeen.insert(n) }
        if !r.readCards.isEmpty { readCardsSeen = unique(r.readCards + readCardsSeen) }
        if let script = r.script { foreignScripts[script, default: 0] += 1 }
        let read = Self.surest(foreignScripts, Self.scriptFrames)
        if read == .latin {
            // It may be one that is there without a picture. See below.
            if let number = Self.surest(numbersSeen, 3), let card = numberOnly[number] { return accept(card, .numberOnly, [], now) }
            if numbersSeen.keys.contains(where: { numberOnly[$0] != nil }) { return .none }
        }
        if r.samePicture.isEmpty {
            if r.foreign, samePicture.isEmpty { foreign = read }
        } else if read != nil, numbersSeen.values.contains(where: { $0 >= 2 }) || foreignFrames >= Self.chooseFrames {
            // Its number would have said that it is there after all, so that is waited for, but not for long.
            foreign = read
            show(r.samePicture)
        }
        // What was reported before isn't in the hand any more.
        if foreign != nil { (accepted, asked, settled) = (nil, nil, []) }
        return .none
    }

    private mutating func show(_ same: [Candidate]) {
        if samePicture.isEmpty { samePicture = Array(same.map(\.card).prefix(Self.choices)) }
    }

    private mutating func forgetUnknown() { (foreign, samePicture, foreignFrames, foreignScripts, otherNumbers) = (nil, [], 0, [:], [:]) }

    /// What was read at least so often, and three times as often as anything else.
    private static func surest<T>(_ read: [T: Int], _ times: Int) -> T? {
        guard let most = read.max(by: { $0.value < $1.value }), most.value >= times,
              read.allSatisfy({ $0.key == most.key || $0.value * 3 <= most.value }) else { return nil }
        return most.key
    }

    /// Whether two printed numbers are easily mixed up: the same length, differing in one character.
    /// A misread digit must never decide between cards with nearly the same picture.
    private static func easilyMixedUp(_ a: String, _ b: String) -> Bool {
        guard a.count == b.count, a != b else { return false }
        var differences = 0
        for (ca, cb) in zip(a, b) where ca != cb {
            differences += 1
            if differences > 1 { return false }
        }
        return differences == 1
    }

    /// The cards with the same picture as the card in view whose number could be taken for a number read on it.
    /// When the number was read with four digits before the line (Gem Packs), any card with the same picture counts;
    /// otherwise only versions of one card, in the same set, in the same language, with the same name, among the
    /// cards with the same artwork.
    private func rivals(of card: Card, in samePicture: [Card], sharing: [Card], read: [String], gemPack: [String]) -> [Card] {
        let broad = card.printed.map(gemPack.contains) == true
        let name = CardName.word(card.name)
        return samePicture.filter { other in
            guard other.id != card.id, let a = card.printed, let b = other.printed, a != b else { return false }
            let mixed = read.contains(b) || read.contains { Self.easilyMixedUp($0, b) } || Self.easilyMixedUp(a, b)
            if broad { return mixed }
            return sharing.contains(other) && mixed && other.setID == card.setID && other.language == card.language
                && name != nil && CardName.word(other.name) == name && Self.easilyMixedUp(a, b)
        }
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

    private func unique(_ candidates: [Candidate]) -> [Candidate] {
        var seen: Set<String> = []
        return candidates.filter { seen.insert($0.card.id).inserted }
    }

    private mutating func accept(_ card: Card, _ how: Match, _ alike: [String], _ now: Double) -> Event {
        accepted = card
        asked = nil
        settled = Set(alike + [card.id])
        endAttempt(now)
        restart()
        return .accept(card, how: how)
    }

    /// The cards already reported: the one accepted or picked, and the card in view the latest question was about
    /// with the cards it offered. Their numbers are remembered, so that a number read clearly since says that
    /// another card is in view.
    private var reported: [Card] { [accepted, asked?.inView].compactMap { $0 } + (asked?.choices ?? []) }

    /// Whether another card is really in view, so that a card already accepted, chosen or asked about may be
    /// replaced or asked about again. With a number read: the number names the best match and that is a card
    /// nobody was given or asked about, or the best match has clearly changed, meaning no reported card is among
    /// the ties. A misread digit that names a neighbour is neither. Without a number the frames that already
    /// reported stay quiet on their own (the reported cards count as settled), so a card not reported is enough.
    /// A number read clearly, frame after frame, says another card is in view too: a reprint has the same
    /// picture, so the picture alone cannot show that the card changed. That holds not for a number one
    /// character from a reported card's, nor for one read with four digits before the line (Gem Packs): a
    /// misread digit must never decide between those. One test for both the asking and the accepting, so that
    /// the state is set and cleared the same way everywhere.
    private func anotherCardInView(_ inView: Card, _ confirmed: Card?, _ ties: [Card], _ r: FrameResult) -> Bool {
        let reportedIDs = [accepted?.id, asked?.inView.id].compactMap { $0 }
        guard !reportedIDs.isEmpty else { return true }
        guard let confirmed else { return !reportedIDs.contains(inView.id) }
        if confirmed.id == inView.id, !reportedIDs.contains(confirmed.id) { return true }
        if !reportedIDs.contains(inView.id) && reportedIDs.allSatisfy({ id in !ties.contains { $0.id == id } }) { return true }
        // A number read clearly says another card is in view, also when the picture is the same (a reprint).
        guard let printed = confirmed.printed, numbersSeen[printed, default: 0] >= Self.versionFrames,
              !r.gemPackPrinted.contains(printed),
              reported.allSatisfy({ $0.printed.map { !Self.easilyMixedUp($0, printed) } ?? true }),
              confirmed.id == inView.id || ties.contains(where: { $0.id == confirmed.id }) || r.sharing.contains(where: { $0.id == inView.id })
        else { return false }
        return true
    }

    /// Asks which card it is. One function for every question, so that the state is set and cleared the same way
    /// everywhere: the card in view and the cards offered are remembered as asked about, the accepted card is
    /// cleared, and the cards offered count as reported. While nothing says another card is in view, the question
    /// does not come back, also after the user picked or dismissed a choice: one misread frame neither accepts
    /// another card nor asks again.
    private mutating func ask(_ choices: [Card], _ alike: [String], _ inView: Card, _ confirmed: Card?, _ ties: [Card], _ r: FrameResult, numberRead: Bool, _ now: Double) -> Event {
        guard anotherCardInView(inView, confirmed, ties, r) else { return .none }
        questionStandsAlone = !numberRead && accepted == nil && asked == nil
        asked = (inView, choices)
        accepted = nil
        settled = Set(alike + choices.map(\.id))
        endAttempt(now)
        restart()
        return .choose(Array(choices.prefix(Self.choices)))
    }

    /// Duration and frame count of the attempt that led to the latest accept or question, or was given up.
    public private(set) var lastAttempt: (ms: Double, frames: Int) = (0, 1)

    private mutating func endAttempt(_ now: Double) { lastAttempt = (now - (attemptStart ?? now), max(attemptFrames, 1)) }

    private mutating func restart() {
        attemptStart = nil; attemptFrames = 0; streak = 0; tieStreak = 0; streakCard = nil; numbersSeen = [:]; scripts = [:]; stamps = 0; stampedIDs = []
        readCardsSeen = []; gemPackSeen = []
        forgetUnknown()
    }
}
