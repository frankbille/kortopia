import Foundation
import KortopiaKit
import Observation

/// What a search looks in, of one card: the portfolio's search and the one among all cards go by the same rule. Folded, and as bytes, so that
/// tens of thousands of cards are looked through while the user types.
nonisolated struct SearchText: Sendable {
    /// Name, number and set, and for the search among all cards also the series and the other names.
    private let text: [UInt8]
    /// A card in another language is also found by it and by the set's code, from the start of a word.
    private let label: [[UInt8]]

    init(_ card: SavedCard, series: String? = nil, names: [String] = []) {
        var all = "\(card.name) \(card.number) \(card.setName)"
        if let series { all += " \(series)" }
        for name in names { all += " \(name)" }
        text = Array(Self.fold(all).utf8)
        label = card.isEnglish ? [] : Self.words(card.setLabel)
    }

    static func words(_ search: String) -> [[UInt8]] { fold(search).split(separator: " ").map { Array($0.utf8) } }

    func has(_ word: [UInt8]) -> Bool {
        let found = text.withUnsafeBytes { text in
            word.withUnsafeBytes { memmem(text.baseAddress, text.count, $0.baseAddress, $0.count) != nil }
        }
        return found || label.contains { $0.starts(with: word) }
    }

    /// The text begins with the card's name.
    func begins(with word: [UInt8]) -> Bool { text.starts(with: word) }

    private static func fold(_ text: String) -> String {
        // Half and full width alike: "ﾋﾟ" is "ピ". Composed again at the end: bytes are compared.
        text.precomposedStringWithCompatibilityMapping.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
    }
}

/// Finds among all cards. What it needs is made once, so that each search is only looking.
nonisolated struct CardFinder: Sendable {
    private struct Entry: Sendable {
        let card: SavedCard
        let text: SearchText
        /// The number without "#" and leading zeros, all of it and what is before the "/".
        let number, head: String
        let language: String
        /// The series of the card's set, and the set as "en/sv01", to narrow the search to.
        let series: String?, setKey: String
    }

    /// By name, set and number.
    private let entries: [Entry]

    init(_ cards: [CatalogCard]) {
        entries = cards.sorted { a, b in
            for (a, b) in [(a.card.name, b.card.name), (a.card.setName, b.card.setName), (a.card.number, b.card.number)] where a != b {
                let order = a.localizedStandardCompare(b)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return a.card.id < b.card.id
        }.map { entry in
            let card = entry.card, number = Self.plain(card.number)
            return Entry(card: card, text: SearchText(card, series: entry.series, names: entry.names + entry.setNames),
                         number: number, head: String(number.prefix { $0 != "/" }), language: card.language,
                         series: entry.series, setKey: card.setKey)
        }
    }

    /// Without a series or other names, as the portfolio's own cards have them.
    init(_ cards: [SavedCard]) {
        self.init(cards.map { CatalogCard(card: $0, series: nil, names: [], setNames: []) })
    }

    /// The cards that have every word of the text, at most `limit`, narrowed to a series or a set when one is chosen. First those with
    /// a word that is their number, then those in the language, then those whose name begins with the first word, and else by name, set
    /// and number.
    func find(_ text: String, first language: String, limit: Int = 100, series: String? = nil, set: String? = nil) -> [SavedCard] {
        let words = SearchText.words(text)
        guard let start = words.first else { return [] }
        // Those of them that can be a number, without leading zeros.
        let numbers = words.map { word in
            let text = String(decoding: word, as: UTF8.self)
            return text.contains(where: \.isNumber) ? Self.plain(text) : nil
        }
        // One list for each rank, the best first.
        var ranks = [[SavedCard]](repeating: [], count: 8)
        for entry in entries {
            if let series, entry.series != series { continue }
            if let set, entry.setKey != set { continue }
            var exact = false
            let matches = words.indices.allSatisfy { index in
                if let number = numbers[index] {
                    if entry.number == number || entry.head == number {
                        exact = true
                        return true
                    }
                    // "12/9" on the way to "12/98", whatever zeros the card's number has.
                    if number.contains("/"), entry.number.hasPrefix(number) { return true }
                }
                return entry.text.has(words[index])
            }
            guard matches else { continue }
            let rank = (exact ? 0 : 4) + (entry.language == language ? 0 : 2) + (entry.text.begins(with: start) ? 0 : 1)
            if ranks[rank].count < limit { ranks[rank].append(entry.card) }
        }
        return Array(ranks.joined().prefix(limit))
    }

    /// "012/098" and "#044" as "12/98" and "44".
    private static func plain(_ number: String) -> String {
        var plain = "", zero = false
        for character in number.lowercased() where character != "#" {
            // A zero that begins a number is left out, unless it is all of it.
            if character == "0", plain.last?.isNumber != true {
                zero = true
                continue
            }
            if zero, !character.isNumber { plain.append("0") }
            zero = false
            plain.append(character)
        }
        if zero { plain.append("0") }
        return plain
    }
}

/// The search among all cards: by hand from the scan screen, and after "Wrong card". One set of rules for both.
@Observable
final class CardSearch {
    /// A series to choose from.
    struct SeriesEntry: Identifiable, Equatable {
        let name: String
        /// How many sets on the phone have it.
        let sets: Int
        var id: String { name }
    }

    /// A set to choose from.
    struct SetEntry: Identifiable, Equatable {
        /// Language and set id, such as "en/sv01".
        let id: String
        let name: String
        /// The set's name in English, when the set is not in English and has one that is not its own name.
        let englishName: String?
        /// Such as "ja", and the set's code, such as "SV2a", as printed on the cards.
        let language: String, code: String
        let releaseDate: String?
        /// How many cards of it are on the phone.
        let cards: Int
    }

    private(set) var cards: [SavedCard] = []
    /// The text that `cards` belong to.
    private(set) var searched = ""
    /// The cards are still being read, or the index is still being built.
    private(set) var loading = false
    /// The series on the phone, A to Z. Empty until `reload()` has read them.
    private(set) var series: [SeriesEntry] = []
    /// The sets to choose from: those of the chosen series, or all of them.
    private(set) var sets: [SetEntry] = []
    private(set) var chosenSeries: String?
    private(set) var chosenSet: SetEntry?

    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let language: String
    @ObservationIgnored private var finder: Task<CardFinder, Never>?
    /// The catalog's change counter as it was when the finder was made.
    @ObservationIgnored private var finderStamp: Int?
    /// The finder's task has delivered its index. It describes the task, not any answer.
    @ObservationIgnored private var finderReady = false
    /// How often the index of all cards has been built. For tests.
    @ObservationIgnored private(set) var finderBuilds = 0
    @ObservationIgnored private var latest = 0
    /// The text last asked for, also one still being searched: a choice made meanwhile searches it, not the last answer.
    @ObservationIgnored private var wanting = ""
    /// The sets as they were read, to derive the lists from.
    @ObservationIgnored private var infos: [CatalogSetInfo] = []
    /// The catalog's change counter as it was before the lists were last read.
    @ObservationIgnored private var listsStamp: Int?
    /// The cards of the chosen set, as they were read.
    @ObservationIgnored private var setCards: (id: String, cards: [SavedCard])?
    /// How a set's cards are read. Tests wrap it to delay the read and say when it begins.
    @ObservationIgnored var readSet: (String) async -> CatalogSet?
    /// How the cards for the index are read. Tests wrap it to delay the build.
    @ObservationIgnored var readAllCards: @Sendable () async -> [CatalogCard]

    /// - Parameter language: its cards come first.
    init(catalog: Catalog, language: String) {
        (self.catalog, self.language) = (catalog, language)
        readSet = { [catalog] id in await Task.detached(priority: .userInitiated) { catalog.set(id) }.value }
        readAllCards = { [catalog] in await catalog.allCardsForSearch() }
    }

    /// Reads the lists of series and sets, and searches again: a chosen set may have changed or gone. Keeps the choices.
    /// The finder is left to `makeFinder()`: while the catalog has not changed, the one there is reused.
    func reload() async {
        // Before the read: a change during it is caught by the next look, not missed.
        let stamp = catalog.changeCount
        infos = await Task.detached(priority: .userInitiated) { [catalog] in catalog.setInfos() }.value
        listsStamp = stamp
        setCards = nil
        derive()
        await search(wanting)
    }

    /// Follows the catalog while the search is open: when it has changed since the lists were read, they are read anew,
    /// the cards of a chosen set are dropped and the finder with them, so that the next search rebuilds it once. The cards
    /// shown are not searched again: they must not jump while somebody reads them. The lists follow live; their sort is
    /// deterministic.
    func follow(every: Duration = .seconds(2)) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: every)
            guard !Task.isCancelled else { return }
            let count = catalog.changeCount
            if let listsStamp, count == listsStamp { continue }
            listsStamp = count
            infos = await Task.detached(priority: .userInitiated) { [catalog] in catalog.setInfos() }.value
            setCards = nil
            finder = nil
            finderStamp = nil
            derive()
        }
    }

    /// Chooses a series, or none. The set choice goes with it, and only the series' sets are listed.
    func choose(series name: String?) async {
        guard chosenSeries != name else { return }
        chosenSeries = name
        chosenSet = nil
        setCards = nil
        derive()
        await search(wanting)
    }

    /// Chooses a set, or none. With one chosen and no text, all of its cards are shown.
    func choose(set entry: SetEntry?) async {
        guard chosenSet?.id != entry?.id else { return }
        chosenSet = entry
        setCards = nil
        await search(wanting)
    }

    /// The lists from what was read: series A to Z, and sets newest first, those without a date last, A to Z among themselves.
    private func derive() {
        var counts: [String: Int] = [:]
        for info in infos { if let series = info.series { counts[series, default: 0] += 1 } }
        series = counts.map { SeriesEntry(name: $0.key, sets: $0.value) }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.name < $1.name : order == .orderedAscending
        }
        sets = infos.filter { chosenSeries == nil || $0.series == chosenSeries }.sorted { a, b in
            switch (a.releaseDate, b.releaseDate) {
            case (let x?, let y?) where x != y: return x > y
            case (nil, _?): return false
            case (_?, nil): return true
            default: break
            }
            let order = a.name.localizedStandardCompare(b.name)
            if order != .orderedSame { return order == .orderedAscending }
            if a.id != b.id { return a.id < b.id }
            return false
        }.map { info in
            let parts = info.id.split(separator: "/", maxSplits: 1)
            let language = String(parts.first ?? "")
            // The name in English, when the set is not in English and has one that is not its own name.
            let english = info.names["en"]
            let englishName = language != "en" && english != info.name ? english : nil
            return SetEntry(id: info.id, name: info.name, englishName: englishName, language: language, code: String(parts.last ?? ""),
                            releaseDate: info.releaseDate, cards: info.cards)
        }
    }

    func search(_ text: String) async {
        latest += 1
        let turn = latest
        wanting = text
        // Also without a text, so that they are ready when somebody has typed one.
        let (finder, isNew) = makeFinder()
        let (series, set) = (chosenSeries, chosenSet)
        guard !text.allSatisfy(\.isWhitespace) else {
            // A chosen set shows all of its cards, in number order, without typing a name.
            if let set {
                // From the cache: nothing to wait for, and nothing to show while waiting.
                if let cached = setCards, cached.id == set.id {
                    (cards, searched, loading) = (cached.cards, text, false)
                    return
                }
                loading = true
                let cards = await cards(of: set.id)
                guard turn == latest else { return }
                (self.cards, searched, loading) = (cards, text, false)
            } else {
                (cards, searched, loading) = ([], text, false)
            }
            return
        }
        // While the index is being built, also one started in the background: a warm one answers at once.
        loading = isNew || !finderReady
        let ready = await finder.value
        finderReady = true
        let setID = set?.id
        let found = await Task.detached(priority: .userInitiated) { [language] in
            ready.find(text, first: language, limit: setID == nil ? 100 : .max, series: series, set: setID)
        }.value
        // A newer text or choice has been searched for since.
        guard turn == latest else { return }
        loading = false
        guard !Task.isCancelled else { return }
        (cards, searched) = (found, text)
    }

    /// The finder, made once and reused while the catalog has not changed since it was made. isNew: this call made it.
    private func makeFinder() -> (task: Task<CardFinder, Never>, isNew: Bool) {
        let stamp = catalog.changeCount
        if let finder, finderStamp == stamp { return (finder, false) }
        let task = Task.detached(priority: .userInitiated) { [readAllCards] in CardFinder(await readAllCards()) }
        (finder, finderStamp) = (task, stamp)
        finderReady = false
        finderBuilds += 1
        return (task, true)
    }

    /// The cards of a set, in number order, read once and kept until the lists are read again.
    private func cards(of id: String) async -> [SavedCard] {
        if let setCards, setCards.id == id { return setCards.cards }
        let set = await readSet(id)
        let cards = CardSorting.byNumber(set?.cards ?? [], descending: false) { $0.number }
        setCards = (id, cards)
        return cards
    }
}
