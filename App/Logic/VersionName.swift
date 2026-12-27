/// What collectors call a version: "reverse-pokeball" is "Poké Ball". These terms are not translated.
enum VersionName {
    static func name(_ key: String) -> String {
        let parts = key.split(separator: "-", maxSplits: 1).map(String.init)
        guard let kind = parts.first else { return "" }
        guard parts.count == 2 else { return word(kind) }
        let rest = parts[1]
        // A pattern says enough by itself.
        if let pattern = patterns[rest] { return pattern }
        if rest.hasPrefix("cosmos-") { return "Cosmos " + stamp(String(rest.dropFirst(7))) }
        if rest.hasPrefix("pokeball-") { return "Poké Ball " + stamp(String(rest.dropFirst(9))) }
        if rest.hasPrefix("galaxy-") { return "Galaxy " + stamp(String(rest.dropFirst(7))) }
        // An edition or printing says enough without "Holo".
        if kind == "normal" || kind == "holo" && printings.contains(where: rest.hasPrefix) { return stamp(rest) }
        return "\(word(kind)) \(stamp(rest))"
    }

    /// The names of the versions of one card, told apart by their finish where they would otherwise be the same.
    static func names(_ keys: [String]) -> [String: String] {
        let names = keys.map(name)
        let twice = Set(names.filter { n in names.filter { $0 == n }.count > 1 })
        return Dictionary(zip(keys, names).map { key, name in
            (key, twice.contains(name) ? "\(word(String(key.prefix { $0 != "-" }))) \(name)" : name)
        }, uniquingKeysWith: { a, _ in a })
    }

    private static let patterns = [
        "pokeball": "Poké Ball", "masterball": "Master Ball", "duskball": "Dusk Ball", "loveball": "Love Ball",
        "friendball": "Friend Ball", "quickball": "Quick Ball", "cosmos": "Cosmos", "energy": "Energy",
        "team-rocket": "Team Rocket", "cracked-ice": "Cracked Ice", "tinsel": "Tinsel",
    ]

    private static let printings = ["1st-edition", "shadowless", "1999-", "missing-expansion-symbol", "no-holo-error"]

    private static let phrases = [
        ("shadowless-red-cheek", "red-cheeks"), ("1999-2000-copyright", "1999–2000"), ("1999-copyright", "1999"),
        ("missing-expansion-symbol", "no-set-symbol"), ("missing-retreat-cost", "no-retreat-cost"),
        ("no-holo-error", "no-holo"), ("missing-hp", "missing-HP"), ("e-reader", "E\u{2011}Reader"), ("wotc", "WotC"),
        ("poketour", "PokéTour"), ("poke-ball", "Poké-Ball"), ("-pokeball", "-Poké-Ball"), ("4-ever", "4Ever"),
        ("center-ny", "center-NY"), ("jr-stamp", "JR-stamp"), ("inquest", "InQuest"), ("pop-tournament", "POP-tournament"), ("mcdonalds", "McDonald's"),
        ("pokemon", "Pokémon"), ("pokeday", "Pokéday"), ("top-thirty-two", "Top 32"), ("top-sixteen", "Top 16"),
        ("top-eight", "Top 8"), ("semi-finalist", "Semifinalist"), ("player-rewards-program", "Player Rewards"),
        ("international-championship-europe", "europe-internationals"),
        ("international-championship-latin-america", "latin-america-internationals"),
        ("international-championship-north-america", "north-america-internationals"), ("pre-release", "prerelease"), ("eb-games", "EB Games"), ("gamestop", "GameStop"), ("2023-24", "2023–24"),
    ]

    private static func stamp(_ key: String) -> String {
        var text = key
        for (from, to) in phrases { text = text.replacingOccurrences(of: from, with: to) }
        return text.split(separator: "-").map { $0 == "or" ? "or" : word(String($0)) }.joined(separator: " ")
    }

    private static func word(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }
}
