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
        return setID.hasSuffix("-P") ? "\(n)/\(setID)" : nil
    }

    /// Set sizes that the source has wrong, as they are printed.
    private static let sizes = ["ja/SM7a": 60, "zh-tw/SH": 53, "zh-tw/SP5": 13]

    /// Whether the number is bottom right, not bottom left, as it was on older cards.
    public static func isOnRight(releaseDate: String, language: String) -> Bool {
        releaseDate < (CardScript(language: language) == .latin ? "2017-01-01" : "2016-12-01")
    }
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
    /// Cards with the same artwork as the best match, in any language.
    var sharing: [Card] = []
    var script: CardScript?

    init(_ lists: [[Candidate]]) { self.lists = lists.filter { !$0.isEmpty } }

    /// How much less alike than the best match in any language a card may be when its number was read. More, and it is a card that isn't in the data,
    /// whose number another one has too.
    static let numberBehind: Float = 0.20
    /// The same when there is no number to go by. A language that is further behind doesn't have the card.
    static let artworkBehind: Float = 0.10
    /// As alike as this, it is the same picture, and not only one that looks a little like it.
    static let samePicture: Float = 0.80

    /// The best match of all languages.
    var top: Candidate? { lists.compactMap(\.first).max { $0.similarity < $1.similarity } }

    /// The card in each language whose number was read, if its artwork is not too far behind the best match. Japanese and Chinese sets are often
    /// of the same size, so that a number fits a card in many of them: there it has to be among the best three.
    var confirmed: [Candidate] {
        guard let top else { return [] }
        return lists.compactMap { list in
            let numbers = readable(for: list[0].card)
            return Self.near(list).first { $0.similarity > top.similarity - Self.numberBehind && $0.card.printed.map(numbers.contains) == true }
        }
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

    /// The cards with the picture that is in view, the most alike first. Often another one is almost as alike, so it can be any of them.
    private func samePicture(without languages: Set<String>) -> [Candidate] {
        guard let top else { return [] }
        let near = lists.joined().filter { $0.similarity > top.similarity - ScanTracker.minMargin }.sorted { $0.similarity > $1.similarity }
        let rest = sharing.filter { card in !near.contains { $0.card.id == card.id } }
        return (near + rest.map { card in lists.joined().first { $0.card.id == card.id } ?? Candidate(card: card, similarity: 0) }).filter { !languages.contains($0.card.language) }
    }

    /// Goes on with the one language that is left, or says that there are several.
    func settle(into result: inout FrameResult, sharing: (Card) -> [Card]) {
        result.printed = printed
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
                if let top, top.similarity >= Self.samePicture { result.samePicture = samePicture(without: fitting) }
                return
            }
            possible.formIntersection(fitting)
            if possible.isEmpty { possible = fitting }
        }
        let lists = lists.filter { possible.contains($0[0].card.language) }
        result.candidates = Array(lists.joined().sorted { $0.similarity > $1.similarity }.prefix(lists.count > 1 ? 50 : 25))
        guard let top = result.candidates.first, let best = self.top else { return }
        // What the text is written with has ruled out the languages where cards look much more like it, so the one that is left doesn't have it.
        // Its number may still say that it does, if the picture isn't too far off.
        if best.similarity - top.similarity >= Self.artworkBehind, !confirmed.contains(where: { possible.contains($0.card.language) }) {
            if best.similarity >= Self.samePicture {
                (result.candidates, result.foreign) = ([], true)
                result.samePicture = samePicture(without: possible)
            } else {
                result.outdone = true
            }
            return
        }
        func own(_ card: Card) -> [Card] { sharing(card).filter { possible.contains($0.language) } }
        if top.similarity >= ScanTracker.presentSimilarity || !confirmed.isEmpty { result.sharing = own(top.card) }
        // Several languages that are written alike: the number or the artwork may still tell them apart, as two cards in one language.
        // In English the number or the artwork is enough, as cards in other languages are read as what they are. For the others the text has to
        // say it. With the number it needn't say which kind of Chinese: those two are numbered differently.
        let language = top.card.language, numbered = confirmed.contains { possible.contains($0.card.language) }
        let certain = possible.count == 1
            ? CardScript(language: language) == .latin || (numbered ? script?.fits(language) == true : script == CardScript(language: language))
            : script != nil && script != .chinese
        if certain {
            let numbers = readable(for: top.card)
            func read(_ card: Card) -> Bool { card.printed.map(numbers.contains) == true }
            result.confirmed = lists.flatMap(Self.near).sorted { $0.similarity > $1.similarity }
                .first { $0.similarity > best.similarity - Self.numberBehind && read($0.card) }?.card ?? result.sharing.first(where: read)
        } else {
            result.severalLanguages = true
            let numbered = lists.compactMap { list in confirmed.first { $0.card.language == list[0].card.language } }
            if !numbered.isEmpty { (result.candidates, result.sharing) = (numbered.sorted { $0.similarity > $1.similarity }, []) }
        }
        if let card = result.confirmed, card.id != top.card.id { result.sharing = own(card) }
    }
}
