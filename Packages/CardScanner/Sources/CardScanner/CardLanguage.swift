import Foundation

/// What a card's text is written with, which says which languages it can be in. The same artwork is printed in several of them, often with the
/// same number, and then nothing else on the card tells them apart.
public enum CardScript: String, Sendable {
    case latin, japanese, traditional, simplified
    /// Chinese, but too little to say which of the two.
    case chinese

    /// The one that cards in this language are printed with, such as "en" or "zh-tw".
    public init(language: String) {
        self = switch language {
        case "ja": .japanese
        case "zh-cn": .simplified
        case _ where language.hasPrefix("zh"): .traditional
        default: .latin
        }
    }

    /// Whether a card in this language can be written so.
    public func fits(_ language: String) -> Bool {
        let other = CardScript(language: language)
        return self == other || self == .chinese && (other == .traditional || other == .simplified)
    }

    /// Nil when there is too little to go by. Japanese text always has kana among its Chinese characters, and Chinese text has none, apart from
    /// single ones that were misread. Both have some Latin letters, but a card in English has nothing else.
    init?(of texts: [String]) {
        let text = texts.joined(separator: " ")
        var kana = 0, han = 0, latin = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3041...0x3096, 0x30A1...0x30FA: kana += 1
            case 0x4E00...0x9FFF: han += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        let asian = kana + han
        if asian >= Self.enough, asian * 3 >= latin {
            if kana >= Self.enoughKana, kana * 4 >= asian { self = .japanese } else if kana * 10 <= asian { self = Self.chinese(text) } else { return nil }
        } else if latin >= Self.enoughLatin, asian * 10 <= latin {
            self = .latin
        } else {
            return nil
        }
    }

    /// By the characters that only one of the two has. Single ones are misread, more often in small print.
    private static func chinese(_ text: String) -> CardScript {
        func changed(by transform: String) -> Int {
            guard let other = text.applyingTransform(StringTransform(transform), reverse: false) else { return 0 }
            return zip(text.unicodeScalars, other.unicodeScalars).count { $0 != $1 }
        }
        let traditional = changed(by: "Hant-Hans"), simplified = changed(by: "Hans-Hant")
        if traditional >= 3, traditional >= 6 * simplified { return .traditional }
        if simplified >= 5, simplified >= 2 * traditional { return .simplified }
        return .chinese
    }

    // Of 500 cards in each language none was read as another with these.
    private static let enough = 10, enoughKana = 6, enoughLatin = 45
}

/// The number as it is printed on cards that aren't in English, whose source doesn't say it: "001/078", or "001/SV-P" on promos.
public enum AsianNumber {
    /// - Returns: as `CardNumberParser` reads it, or nil when the card prints none.
    public static func printed(number: String, setID: String, official: Int, releaseDate: String, language: String) -> String? {
        // The sets before VS had the Pokémon's own number, or none at all.
        guard CardScript(language: language) != .latin, releaseDate >= "2001-07-01", !number.isEmpty, number.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(number) else { return nil }
        let official = sizes["\(language)/\(setID)"] ?? official
        if official > 0 { return "\(n)/\(official)" }
        if setID.hasSuffix("-P") { return "\(n)/\(setID)" }
        // Gem Packs 1 to 3 print no set size; the number after the line varies from card to card.
        // The four digits before the line are the card's own number.
        if number.count == 4 { return "\(n)" }
        return nil
    }

    /// Set sizes that the source has wrong, as they are printed.
    private static let sizes = ["ja/SM7a": 60, "zh-tw/SH": 53, "zh-tw/SP5": 13]

    /// Whether the number is bottom right, not bottom left, as it was on older cards.
    public static func isOnRight(releaseDate: String, language: String) -> Bool {
        releaseDate < (CardScript(language: language) == .latin ? "2017-01-01" : "2016-12-01")
    }
}

/// A card found by a read number in the index, with its own similarity to the frame.
struct NumberMatch {
    var candidate: Candidate
    /// The number was read with four digits before the line, as Gem Packs print them: this card may confirm.
    /// A looked-up regular number never confirms, it is for the choices only.
    var confirms: Bool
}

/// What one frame says about which card it is, looked at in each language by itself, and which languages it can be.
///
/// Within a language everything is decided as if there were no others. So a card in English isn't asked about more often because the same artwork
/// is printed in Japanese, as long as its number or its text says that it is the English one.
struct Languages {
    /// The best matches in each language.
    var lists: [[Candidate]]
    /// Numbers read in the bottom corners.
    var printed: [String] = []
    /// The numbers read with four digits before the line, as Gem Packs print them.
    var gemPackPrinted: [String] = []
    /// Cards found by a read number in the index, with their own similarity to the frame. Only the ones whose number
    /// was read with four digits before the line (Gem Packs) may confirm; the rest are for the choices only.
    var numberMatches: [NumberMatch] = []
    /// Cards with the same artwork as the best match, in any language.
    var sharing: [Card] = []
    var script: CardScript?

    init(_ lists: [[Candidate]]) { self.lists = lists.filter { !$0.isEmpty } }

    /// The languages that are still left when all has been said. Set by `settle`.
    private var left: Set<String> = []

    /// How much less alike than the best match in any language a card may be when its number was read. More, and it is a card that isn't in the
    /// data, whose number another one has too.
    static let numberBehind: Float = 0.20
    /// How much less alike than the best match a card found by a read number in the index may be and still be used.
    /// Further behind, the read number is another card's: a looked-up card needs some likeness, or the question has
    /// only wrong cards. Measured on unknown cards and the 16 photos: 0.20 keeps IMG_6506 and IMG_6509 asked with the
    /// right card; 0.15 loses them.
    static let lookedUpBehind: Float = 0.20
    /// How much less alike than the card whose number was read a card in the other kind of Chinese with the same number may be
    /// and still be asked about. Further behind, it is an unrelated card that happens to share the number.
    static let twinMargin: Float = 0.10
    /// The same when there is no number to go by. A language that is further behind doesn't have the card.
    static let artworkBehind: Float = 0.10
    /// When the best match has the very picture that is in view, and not only one like it: this alike, or a little less and this far ahead of all
    /// cards with another picture. A quite different picture can come to 0.83.
    static let surePicture: Float = 0.85, clearPicture: Float = 0.75
    /// When the name was read as well, a card this alike and this close to the best match has the picture.
    static let namedPicture: Float = 0.70, namedBehind: Float = 0.03

    /// The best match of all languages.
    var top: Candidate? { lists.compactMap(\.first).max { $0.similarity < $1.similarity } }

    /// The card in each language whose number was read, if its artwork is not too far behind the best match. Japanese and Chinese sets are often
    /// of the same size, so that a number fits a card in many of them: there it has to be among the best three. A card found by its printed
    /// number (Gem Packs) is taken whatever rank the picture search gave it.
    var confirmed: [Candidate] {
        guard let top else { return [] }
        var found = lists.compactMap { list in
            let numbers = readable(for: list[0].card)
            return Self.near(list).first { $0.similarity > top.similarity - Self.numberBehind && $0.card.printed.map(numbers.contains) == true }
        }
        for m in numberMatches where m.confirms && m.candidate.similarity > top.similarity - Self.lookedUpBehind
            && !found.contains(where: { $0.card.id == m.candidate.card.id }) {
            found.append(m.candidate)
        }
        return found
    }

    private static func near(_ list: [Candidate]) -> ArraySlice<Candidate> {
        CardScript(language: list[0].card.language) == .latin ? list[...] : list.prefix(3)
    }

    /// The reader can lose a first digit: "14/130" read on "114/130" is not the card numbered 14.
    private func readable(for best: Card) -> [String] {
        printed.filter { n in best.printed.map { $0.count > n.count && $0.hasSuffix(n) } != true }
    }

    /// The languages that the card can be in, going by its number and artwork.
    private var possible: Set<String> {
        guard let top else { return [] }
        let confirmed = confirmed
        if let best = confirmed.max(by: { $0.similarity < $1.similarity }) {
            var languages = Set(confirmed.map(\.card.language))
            // The number may have been read wrongly, or belong to another card: the artwork says clearly that it is in another language.
            if top.similarity - best.similarity >= ScanTracker.minMargin { languages.insert(top.card.language) }
            return languages
        }
        let near = lists.compactMap(\.first).filter { $0.similarity > top.similarity - ScanTracker.minMargin }.map(\.card.language)
        return Set(near + [top.card.language] + sharing.map(\.language))
    }

    /// Reading the text takes longer than reading the number, so only when something depends on it: when several languages are possible, or
    /// when there is nothing but the artwork to go by. That is often printed in languages the scanner doesn't have. Outside English the same goes
    /// for the number: a set has the same ones in Japanese and Chinese, and is often known in only one of them.
    var needsScript: Bool {
        guard let top else { return false }
        return possible.count > 1 || possible.contains { CardScript(language: $0) != .latin } || confirmed.isEmpty && top.similarity >= ScanTracker.minSimilarity
    }

    /// The cards in other languages that have the very picture in view, the most alike first. Empty when that isn't sure. Often a card with another
    /// picture is as alike, so it can be any of them.
    /// - Parameters:
    ///   - names: what is written at the top of the card, if it was read.
    ///   - sharing: `CardIndex.sharingArtwork`.
    func samePicture(names: [String] = [], sharing: (Card) -> [Card]) -> [Candidate] {
        guard let top, top.similarity >= Self.namedPicture else { return [] }
        let all = lists.joined().sorted { $0.similarity > $1.similarity }
        let same = Set(([top.card] + self.sharing).map(\.id)), next = all.first { !same.contains($0.card.id) }?.similarity ?? 0
        var found: [Candidate] = []
        let read = Set(names.flatMap(CardName.words))
        if !read.isEmpty {
            found = all.filter { $0.similarity >= Self.namedPicture && $0.similarity > top.similarity - Self.namedBehind && CardName.word($0.card.name).map(read.contains) == true }
        }
        if found.isEmpty, top.similarity >= Self.surePicture || top.similarity >= Self.clearPicture && top.similarity - next >= ScanTracker.minMargin {
            found += all.filter { $0.similarity > top.similarity - Self.namedBehind }
        }
        // The same picture in yet other languages is often a little less alike.
        let more = found.map(\.card).flatMap(sharing)
        found += all.filter { it in more.contains { $0.id == it.card.id } }
        var seen: Set<String> = []
        return found.filter { !left.contains($0.card.language) && seen.insert($0.card.id).inserted }.sorted { $0.similarity > $1.similarity }
    }

    /// For a card that isn't there: whether another language has its picture. Without the text that can only be said when its number is another one.
    /// - Parameter setSizes: a number from a set of another size says more by itself, or was misread.
    func findPicture(into result: inout FrameResult, setSizes: Set<Int>, sharing: (Card) -> [Card], names: () throws -> [String]) rethrows {
        if result.foreign || result.outdone {
            guard let top, top.similarity >= Self.namedPicture else { return }
            let same = samePicture(names: try names(), sharing: sharing)
            guard !same.isEmpty else { return }
            (result.samePicture, result.candidates) = (same, [])
            (result.foreign, result.outdone) = (true, false)
        } else if script == nil, confirmed.isEmpty, needsScript, printed.contains(where: { $0.contains("/") }) {
            var others = self
            others.left = []
            let same = others.samePicture(sharing: sharing)
            if let number = otherNumber(than: same.map(\.card)), Self.size(of: number).map(setSizes.contains) == true { (result.samePicture, result.otherNumber) = (same, number) }
        }
    }

    /// A number that was read and that none of these cards prints, nor one that is easily misread as it: neither the number nor the set size is theirs.
    func otherNumber(than cards: [Card]) -> String? {
        let own = Set(cards.compactMap(\.printed).filter { $0.contains("/") }.flatMap(Self.parts))
        return own.isEmpty ? nil : printed.first { $0.contains("/") && own.isDisjoint(with: Self.parts($0)) }
    }

    private static func size(of printed: String) -> Int? { printed.split(separator: "/").last.flatMap { Int($0) } }

    private static func parts(_ printed: String) -> [String] {
        let parts = printed.split(separator: "/", maxSplits: 1)
        return zip(["", "/"], parts).map { $0 + $1 }
    }

    /// Goes on with the one language that is left, or says that there are several.
    ///
    /// - Parameter twin: for a card, any card in the other kind of Chinese with the same printed number, and its own similarity
    ///   to the frame. Nil when there is none. The number can't say which of the two kinds it is when the twin's picture is not
    ///   clearly further from the frame than the card whose number was read.
    /// - Parameter likeness: a card's own similarity to the frame, for one that isn't among the matches.
    mutating func settle(into result: inout FrameResult, sharing: (Card) -> [Card], twin: (Card) -> (Card, Float)? = { _ in nil },
                         likeness: (Card) -> Float? = { _ in nil }) {
        result.printed = printed
        result.gemPackPrinted = gemPackPrinted
        result.script = script
        if let top = self.top {
            result.otherLanguages = lists.flatMap { list in list.prefix { $0.similarity > top.similarity - ScanTracker.minMargin }.map(\.card) } + self.sharing
        }
        var possible = possible
        if let script {
            let fitting = Set(lists.map { $0[0].card.language }.filter(script.fits))
            // It is written with something that none of the cards it looks like is. Then it isn't any of them.
            guard lists.contains(where: { fitting.contains($0[0].card.language) && $0[0].similarity >= ScanTracker.presentSimilarity }) else {
                result.foreign = true
                left = fitting
                return
            }
            possible.formIntersection(fitting)
            if possible.isEmpty { possible = fitting }
        }
        left = possible
        let lists = lists.filter { possible.contains($0[0].card.language) }
        result.candidates = Array(lists.joined().sorted { $0.similarity > $1.similarity }.prefix(lists.count > 1 ? 50 : 25))
        guard let top = result.candidates.first, let best = self.top else { return }
        // The cards whose number was read: among the near matches and the cards found by their number, in a language
        // that is still possible, whatever rank the picture search gave them. Too far behind to confirm gates
        // accepting them, not asking about them. A card found by a read number is used only within `lookedUpBehind`
        // of the best match: further behind, the read number is another card's. Looked-up cards are only for the
        // choices unless their number was read with four digits before the line, and only in a language that fits
        // the script that was read, if one was read.
        let numbers = readable(for: top.card)
        func read(_ card: Card) -> Bool { card.printed.map(numbers.contains) == true }
        let lookedUp = numberMatches.filter { $0.candidate.similarity > best.similarity - Self.lookedUpBehind }
        let found = (lists.flatMap(Self.near) + lookedUp.filter { $0.confirms && possible.contains($0.candidate.card.language) }.map(\.candidate)).sorted { $0.similarity > $1.similarity }
        // The cards with the read number, looked up in the index: shown among the choices when no card is
        // confirmed, the most alike first. Only a language that fits the script that was read, if one was read.
        var readCards = found.filter { read($0.card) }
        for m in lookedUp where read(m.candidate.card) && (script.map { $0.fits(m.candidate.card.language) } ?? true)
            && !readCards.contains(where: { $0.card.id == m.candidate.card.id }) {
            readCards.append(m.candidate)
        }
        result.readCards = readCards.sorted { $0.similarity > $1.similarity }
        // What the text is written with has ruled out the languages where cards look much more like it, so the one that is left doesn't have it.
        // Its number may still say that it does, if the picture isn't too far off.
        // A language that has a card with the same picture has it after all: only this one's picture is a poorer one there.
        // A number read with four digits before the line says so too: it names one card per set, looked up by number,
        // so it is asked about rather than ruled out. A number that only fits a near match may be another card's.
        if best.similarity - top.similarity >= Self.artworkBehind, !confirmed.contains(where: { possible.contains($0.card.language) }),
           !self.sharing.contains(where: { possible.contains($0.language) }) {
            result.outdone = true
            return
        }
        func own(_ card: Card) -> [Card] { sharing(card).filter { possible.contains($0.language) } }
        if top.similarity >= ScanTracker.presentSimilarity || !confirmed.isEmpty { result.sharing = own(top.card) }
        // Several languages that are written alike: the number or the artwork may still tell them apart, as two cards in one language.
        // In English the number or the artwork is enough, as cards in other languages are read as what they are. For the others the text has to
        // say it. The two kinds of Chinese share pictures and numbers in some sets: when the text can't say which kind it is, a number is
        // only enough when no card in the other kind has the same printed number and a picture not clearly further from the frame.
        // The twin is asked for the card that would be confirmed, not the top match: a reprint nearly as alike can be on top, and its
        // number has no twin, while the card whose number was read does. It is compared with that card's own likeness, not the top match's:
        // an unrelated card with the same number is further behind than a real twin.
        let language = top.card.language, numbered = confirmed.contains { possible.contains($0.card.language) }
        let wouldConfirm = found.first { $0.similarity > best.similarity - Self.numberBehind && read($0.card) }?.card ?? result.sharing.first(where: read)
        let readSimilarity = wouldConfirm.map { card in found.first { $0.card.id == card.id }?.similarity ?? likeness(card) ?? top.similarity } ?? top.similarity
        // The text says Chinese without the kind, or couldn't be read at all: a twin must be among the choices.
        let twinResult = (script == .chinese || script == nil) && wouldConfirm != nil ? twin(wouldConfirm!) : nil
        let twinBlocks = twinResult.map { $0.1 > readSimilarity - Self.twinMargin } ?? false
        let certain = !twinBlocks && (possible.count == 1
            ? CardScript(language: language) == .latin || (numbered ? script?.fits(language) == true : script == CardScript(language: language))
            : script != nil && script != .chinese)
        if certain {
            result.confirmed = wouldConfirm
        } else {
            result.severalLanguages = true
            // All the cards whose number was read come first, the most alike first: two packs can share one
            // number, and the question must not leave one of them out. The picture matches stay among the choices,
            // because a misread number may have named another card than the one in view.
            var seen: Set<String> = []
            let numbered = confirmed.filter { possible.contains($0.card.language) && seen.insert($0.card.id).inserted }
                .sorted { $0.similarity > $1.similarity }
            if !numbered.isEmpty {
                let ids = Set(numbered.map(\.card.id))
                result.sharing = result.candidates.filter { !ids.contains($0.card.id) }.map(\.card) + result.sharing
                result.candidates = numbered
            }
            // A twin in the other kind of Chinese must be among the choices, also when its picture is a poorer match.
            if let (twinCard, _) = twinResult, !result.candidates.contains(where: { $0.card.id == twinCard.id }) && !result.sharing.contains(where: { $0.id == twinCard.id }) {
                result.sharing.append(twinCard)
            }
        }
        if let card = result.confirmed, card.id != top.card.id { result.sharing = own(card) }
    }
}

/// The name at the top of a card, as far as it can be compared between languages: traditional and simplified Chinese ones are mostly the same,
/// apart from how the characters are written.
enum CardName {
    /// The Chinese or Japanese part of a card's name, without "ex" and the like. Nil when that is too little to tell anything.
    static func word(_ name: String) -> String? {
        let word = words(name).joined()
        return word.count >= 2 ? word : nil
    }

    /// Each run of such characters in a text. "从伊布进化" isn't the name 伊布.
    static func words(_ text: String) -> [String] {
        (text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text)
            .split { !$0.unicodeScalars.allSatisfy { (0x3041...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) } }.map(String.init)
    }
}
