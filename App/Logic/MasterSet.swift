import KortopiaKit

/// The master set: every card of a set in every version that comes in its packs. What counts, why, and the sets that decided the numbers
/// here are in docs/ARCHITECTURE.md, "The master set".
struct MasterSet {
    /// One of the versions that a card needs.
    private struct Place {
        /// As a version: "normal", "holo", "reverse", "reverse-pokeball".
        let kind: String
        /// The versions in the card list that fill it: a first edition is the ordinary card too. Nil: the list has none for the card, so any does.
        let versions: Set<String>?

        func isFilled(by owned: Set<String>) -> Bool { versions.map { !$0.isDisjoint(with: owned) } ?? !owned.isEmpty }
    }

    /// How far we are with one card.
    struct Progress: Equatable {
        let owned: Int, total: Int
        /// What the missing versions are, in the card's order.
        let missing: [String]
        /// The versions we have that don't count, such as a stamped one.
        let uncounted: [String]
        /// Never for a card that isn't in the card list.
        var complete: Bool { total > 0 && owned == total }
    }

    /// A kind of reverse that fewer cards of the set have comes from a product, or is a mistake in the list.
    private static let fewest = 5
    /// A kind of reverse that we don't know is a new pattern when so many cards have it. Stamps are on fewer.
    private static let newPattern = 20
    private static let patterns: Set = ["reverse", "reverse-pokeball", "reverse-masterball", "reverse-duskball", "reverse-loveball", "reverse-friendball",
                                        "reverse-quickball", "reverse-greatball", "reverse-energy", "reverse-team-rocket"]
    /// When the card was printed, not another version of it.
    private static let printings = ["-1st-edition", "-shadowless", "-1999-2000-copyright", "-1999-copyright"]

    private let places: [String: [Place]]
    /// All versions in the set.
    let total: Int

    /// Nil: it can't be counted, because the card list doesn't know the versions of this set well enough. A wrong count is worse than none.
    init?(_ set: CatalogSet) {
        // The other languages lack too many versions. And cards are missing when there are fewer than the printed number.
        guard set.id.hasPrefix("en/"), !set.cards.isEmpty, set.cards.count >= set.official else { return nil }
        // Every set has a holo card. Where none is, the list has just called all of them normal.
        guard set.cards.contains(where: { $0.versions.contains { Self.isA("holo", $0) } }) else { return nil }
        // Normal and holo are one place, as the other one is a rare exception from a product. Here it isn't: both are in the packs.
        let both = set.cards.count { card in card.versions.contains { Self.isA("normal", $0) } && card.versions.contains { Self.isA("holo", $0) } }
        guard both * 6 <= set.cards.count else { return nil }

        let kinds = set.cards.map { card in card.versions.map { Self.kind($0, of: card, in: set.id) } }
        var cards: [String: Int] = [:]
        for kinds in kinds { for kind in Set(kinds) where Self.isA("reverse", kind) { cards[kind, default: 0] += 1 } }
        guard !cards.contains(where: { $0.value >= Self.newPattern && !Self.patterns.contains($0.key) }) else { return nil }
        let reverses = Self.patterns.filter { cards[$0, default: 0] >= Self.fewest }

        var places: [String: [Place]] = [:]
        for (card, kinds) in zip(set.cards, kinds) {
            func versions(_ kind: (String) -> Bool) -> Set<String> { Set(zip(card.versions, kinds).filter { kind($0.1) }.map(\.0)) }
            let isOrdinary = { $0 == "normal" || $0 == "holo" }
            var found: [Place]
            if let kind = kinds.first(where: isOrdinary) {
                found = [Place(kind: kind, versions: versions(isOrdinary))]
            } else if let first = kinds.first {
                // Only as a gold card, a stamped promo or a reverse: then that is what the card is.
                found = [Place(kind: first, versions: versions { $0 == first })]
            } else {
                found = [Place(kind: "", versions: nil)]
            }
            for kind in Portfolio.unique(kinds) where reverses.contains(kind) && kind != found[0].kind {
                found.append(Place(kind: kind, versions: versions { $0 == kind }))
            }
            places[card.id] = found
        }
        self.places = places
        total = places.values.reduce(0) { $0 + $1.count }
    }

    /// How many of the set's versions we have.
    /// - Parameter entries: ours of a card. They are asked for card by card, as looking through a large portfolio takes longer than all the rest.
    func owned(_ entries: (_ cardID: String) -> [PortfolioEntry]) -> Int {
        places.reduce(0) { sum, card in
            let ours = entries(card.key)
            if ours.isEmpty { return sum }
            let owned = Set(ours.map(\.version))
            return sum + card.value.count { $0.isFilled(by: owned) }
        }
    }

    /// - Parameter versions: those we have of the card.
    func progress(of cardID: String, versions: [String]) -> Progress {
        let places = places[cardID] ?? [], owned = Set(versions)
        let missing = places.filter { !$0.isFilled(by: owned) }.map(\.kind)
        return Progress(owned: places.count - missing.count, total: places.count, missing: missing,
                        uncounted: versions.filter { version in !places.contains { $0.isFilled(by: [version]) } })
    }

    /// The version without when it was printed: "holo-shadowless-1st-edition" is "holo".
    private static func kind(_ version: String, of card: SavedCard, in set: String) -> String {
        // The later EX sets have their logo on the reverse cards, and some are listed as a normal or holo card with it.
        if set.hasPrefix("en/ex"), version.hasSuffix("-set-logo"),
           version == "reverse-set-logo" || !card.versions.contains(where: { isA("reverse", $0) }) { return "reverse" }
        var kind = version
        while let printing = printings.first(where: kind.hasSuffix) { kind.removeLast(printing.count) }
        return kind
    }

    private static func isA(_ finish: String, _ version: String) -> Bool { version == finish || version.hasPrefix(finish + "-") }
}

/// What the set screen says about a card of a master set.
enum MasterText {
    /// "Missing: Reverse", or how many when the names would be too long. Nil: nothing is missing that has a name.
    static func missing(_ progress: MasterSet.Progress, all: Bool = false) -> String? {
        let names = progress.missing.filter { !$0.isEmpty }.map(VersionName.name)
        if names.isEmpty { return nil }
        if names.count > 2 && !all { return String(localized: "Missing: \(names.count) versions") }
        return String(localized: "Missing: \(names.joined(separator: ", "))")
    }

    /// For VoiceOver, in place of the sign on the picture. Nil: the card isn't in the card list, so it has no number of versions.
    static func spoken(_ progress: MasterSet.Progress) -> String? {
        if progress.total == 0 { return nil }
        return progress.complete ? String(localized: "All versions") : String(localized: "\(progress.owned) of \(progress.total) versions")
    }

    /// "Not counted: Moonlight Stamp": why a card that we have isn't ticked.
    static func uncounted(_ progress: MasterSet.Progress, of card: SavedCard) -> String? {
        if progress.uncounted.isEmpty { return nil }
        let names = VersionName.names(Portfolio.unique(card.versions + progress.uncounted))
        return String(localized: "Not counted: \(progress.uncounted.map { names[$0] ?? VersionName.name($0) }.joined(separator: ", "))")
    }
}
