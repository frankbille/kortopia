import Foundation

/// A portfolio and prices in memory, for previews and the app's `-preview` mode. Needs no server.
/// Cards and prices are real ones from December 2026.
public enum SampleData {
    /// - Parameters:
    ///   - history: of so many days, the last one today, it also has what the portfolio was worth.
    ///   - asian: with cards in Japanese and Chinese too, as the oldest.
    ///   - invented: only cards that don't exist, for pictures that anybody may see.
    ///   - graded: there are prices for two of the grades among those, as made up as they are.
    public static func database(history: Int = 0, asian: Bool = false, invented: Bool = false, graded: Bool = false) throws -> PortfolioDatabase {
        let samples = invented ? Self.invented : samples + (asian ? Self.asian : [])
        let database = try PortfolioDatabase.inMemory()
        let now = Date()
        for (index, sample) in samples.enumerated() {
            let ids = try database.add(sample.card, version: sample.version, count: sample.quantity, at: now.addingTimeInterval(TimeInterval(-index * 86_400)))
            // The last one added is the newest.
            for (id, condition) in zip(ids.reversed(), sample.conditions) { try database.change([id], condition: condition) }
            for (id, grading) in zip(ids.reversed(), sample.gradings) where grading != nil { try database.change([id], grading: grading) }
        }
        try database.db.write { _ = try PortfolioDatabase.save($0, shares) }
        try database.store(gradingCompanies)
        try database.pretendSent()
        let graded = graded && invented ? gradedPrices : []
        if !graded.isEmpty { try database.store(graded) }
        if history > 0 { try database.store(days(history, worth: worth(samples, without: graded), graded: graded.reduce(0) { $0 + $1.amount })) }
        return database
    }

    /// One copy of each is in `invented`, among others that have no price for their grade. Some days old, as they usually are.
    static var gradedPrices: [GradedPrice] {
        let today = Day(Date()).number
        return [("095", "9", 9_650, 3), ("097", "10", 41_200, 1)].map { number, grade, amount, ago in
            GradedPrice(key: .init(cardID: "en/moss1-\(number)", version: "holo", company: "psa", grade: grade), source: "pokeinvest", currency: "USD",
                        day: Day(number: today - ago), amount: amount)
        }
    }

    /// What the sample's copies are worth today, in cents, but for those that have one of these prices.
    static func worth(_ samples: [Sample] = samples, without graded: [GradedPrice] = []) -> Int {
        samples.reduce(0) { sum, sample in
            guard let price = sample.prices.first(where: { $0.version == sample.version }) else { return sum }
            return (0..<sample.quantity).reduce(sum) { sum, copy in
                if copy < sample.gradings.count, let grading = sample.gradings[copy], graded.contains(where: {
                    $0.key == .init(cardID: sample.card.id, version: sample.version, company: grading.company, grade: grading.grade)
                }) { return sum }
                return sum + (shares.cents(of: price, condition: copy < sample.conditions.count ? sample.conditions[copy] : "",
                                    graded: copy < sample.gradings.count && sample.gradings[copy] != nil) ?? 0)
            }
        }
    }

    /// Made up, but the same each time: backwards from what the portfolio is worth today, so that the last day agrees with it to the cent.
    /// - Parameter graded: what the copies with a price for their grade are worth today, in hundredths of a dollar. No such copy came or went.
    static func days(_ count: Int, worth: Int = worth(), graded: Int = 0) -> [PortfolioDay] {
        var dice = Dice(state: 1), gradedDice = Dice(state: 2), graded = graded
        func part(fromPrices: Int?) -> [PortfolioDay.Graded] {
            graded == 0 ? [] : [.init(source: "pokeinvest", currency: "USD", value: graded, fromPrices: fromPrices, fromCards: fromPrices.map { _ in 0 })]
        }
        var day = Day(Date()), value = worth
        var days: [PortfolioDay] = []
        for ago in 0..<max(count - 1, 0) {
            // What came in, or went out, on this day. In shares of the value, so that it stays above zero however far back.
            let year = ago % 365
            var cards = 0
            if count <= 7 {
                if ago == 0 { cards = value * 4 / 100 }
            } else if ago == 40 {
                cards = 184_484 // the Umbreon
            } else if ago == 75 {
                cards = -value * 6 / 100
            } else if [12, 40, 118, 160, 205, 248, 291, 337].contains(year) {
                cards = value * Int.random(in: 3...8, using: &dice) / 100
            }
            // Up to about 1.2 % a day, a little more often up than down.
            let move = Double.random(in: -0.011...0.012, using: &dice)
            let fromPrices = Int((Double(value - cards) * move / (1 + move)).rounded())
            // These are renewed every few days.
            let gradedMove = ago % 4 == 1 ? Int(Double(graded) * Double.random(in: -0.02...0.025, using: &gradedDice)) : 0
            days.append(PortfolioDay(day: day, value: value, fromPrices: fromPrices, graded: part(fromPrices: gradedMove)))
            value -= cards + fromPrices
            graded -= gradedMove
            day = Day(number: day.number - 1)
        }
        days.append(PortfolioDay(day: day, value: value, fromPrices: nil, graded: part(fromPrices: nil)))
        return days.reversed()
    }

    /// As if they had come from a server.
    static let shares = ConditionShares(["mint": 100, "near-mint": 100, "excellent": 90, "good": 75, "light-played": 55, "played": 40, "poor": 30])

    public static func empty() throws -> PortfolioDatabase {
        let database = try PortfolioDatabase.inMemory()
        try database.pretendSent()
        return database
    }

    /// Made up, but about right, and of yesterday, as the bank's usually are.
    public static let rates = ExchangeRates(day: Day(number: Day(Date()).number - 1), rates: [
        "EUR": 1, "USD": 1.17, "JPY": 184, "CZK": 24.3, "DKK": 7.46, "GBP": 0.87, "HUF": 385, "PLN": 4.23, "RON": 5.08, "SEK": 10.9,
        "CHF": 0.93, "ISK": 147, "NOK": 11.8, "TRY": 50, "AUD": 1.77, "BRL": 6.3, "CAD": 1.61, "CNY": 8.25, "HKD": 9.1, "IDR": 19500,
        "ILS": 3.78, "INR": 105, "KRW": 1700, "MXN": 21, "MYR": 4.8, "NZD": 2.02, "PHP": 69, "SGD": 1.51, "THB": 36.9, "ZAR": 19.6,
    ])

    /// What the dollar was worth on each day up to `rates`, as made up.
    static var rateHistory: [ExchangeRates] {
        var dice = Dice(state: 3), dollar = rates.rates["USD"]!
        return (0..<800).map { ago in
            defer { dollar = min(max(dollar * Double.random(in: 0.997...1.003, using: &dice), 1.05), 1.25) }
            return ExchangeRates(day: Day(number: rates.day.number - ago), rates: ["USD": dollar])
        }
    }

    /// The cards of the portfolio with their prices, and `sets` as they are.
    /// - Parameter rates: false as before any exchange rates have come.
    public static func catalog(_ sets: [CatalogSet] = [], rates: Bool = true) throws -> Catalog {
        let catalog = Catalog.inMemory()
        if rates {
            try catalog.store(Self.rates)
            try catalog.store(rateHistory)
        }
        for set in sets { try catalog.store(set, cardNames: cardNames, withoutPictures: withoutPictures) }
        let today = Day(Date()).text
        for sample in samples + asian + others + invented + inventedOthers { try catalog.store(CardPrices(cardID: sample.card.id, day: today, prices: sample.prices)) }
        for (ref, prices) in missing { try catalog.store(CardPrices(cardID: "en/\(ref)", prices: prices)) }
        try catalog.markComplete()
        return catalog
    }

    /// Prices of cards of 151 that the sample doesn't own, so that the set screen shows some.
    static var missing: [(String, [VersionPrice])] {
        func both(_ normal: (Double, Double), _ reverse: (Double, Double)) -> [VersionPrice] {
            [price("normal", normal.0, normal.1), price("reverse", reverse.0, reverse.1)]
        }
        return [
            ("sv03.5-001", both((0.14, 0.02), (0.38, 0.05))),
            ("sv03.5-002", both((0.19, 0.02), (0.5, 0.02))),
            ("sv03.5-003", [price("holo", 2.51, 0.6)]),
            ("sv03.5-004", both((0.13, 0.02), (0.5, 0.02))),
            ("sv03.5-005", both((0.14, 0.02), (0.45, 0.02))),
            ("sv03.5-007", both((0.16, 0.02), (0.45, 0.02))),
            ("sv03.5-009", [price("holo", 3.17, 1)]),
            ("sv03.5-151", [price("holo", 7.58, 2.9)]),
        ]
    }

    struct Sample {
        var card: SavedCard
        var version: String
        var quantity: Int
        var prices: [VersionPrice]
        /// Of the copies, from the newest on. The rest have none.
        var conditions: [String] = []
        /// The same. Nil: that one isn't graded.
        var gradings: [Grading?] = []
    }

    private static func sample(_ ref: String, _ name: String, _ number: String, _ setName: String,
                               _ version: String, _ quantity: Int, _ prices: [VersionPrice], language: String = "en",
                               versions: [String]? = nil, conditions: [String] = [], gradings: [Grading?] = []) -> Sample {
        let setID = String(ref.prefix { $0 != "-" })
        return Sample(card: SavedCard(id: "\(language)/\(ref)", name: name, number: number, setID: setID, setName: setName,
                                      versions: versions ?? prices.map(\.version)),
                      version: version, quantity: quantity, prices: prices, conditions: conditions, gradings: gradings)
    }

    private static func price(_ version: String, _ eur: Double, _ low: Double) -> VersionPrice {
        VersionPrice(version: version, eur: eur, eurLow: low)
    }

    /// The sets of the sample cards. All other cards in them have made-up names.
    public static var sets: [CatalogSet] {
        var known: [String: [SavedCard]] = [:]
        for card in (samples + asian + others + invented + inventedOthers).map(\.card) { known["\(card.id.prefix { $0 != "/" })/\(card.setID)", default: []].append(card) }
        return released.sorted { $0.key < $1.key }.compactMap { id, set in
            guard let one = known[id]?.first else { return nil }
            let cards = Dictionary(known[id]!.map { (Int($0.id.split(separator: "-").last!) ?? 0, $0) }, uniquingKeysWith: { a, _ in a })
            let sizes = one.number.split(separator: "/"), official = sizes.count > 1 ? Int(sizes[1]) ?? 0 : 0
            var dice = Dice(state: UInt64(set.cards))
            return CatalogSet(id: id, name: one.setName, releaseDate: set.day, official: official, cards: (1...set.cards).map { number in
                let name = (0..<Int.random(in: 2...4, using: &dice)).map { _ in syllables.randomElement(using: &dice)! }.joined().capitalized
                let digits = one.id.split(separator: "-").last!.count, text = String(format: "%0\(digits)d", number)
                return cards[number] ?? SavedCard(id: "\(id)-\(text)", name: name, number: official > 0 ? "\(text)/\(sizes[1])" : text, setID: one.setID,
                                                  setName: one.setName, versions: number > official ? ["holo"] : ["normal", "reverse"] + (id == "en/moss1" && number % 2 == 0 ? ["reverse-pokeball", "reverse-masterball"] : []))
            }, series: series[id] ?? nil, names: setNames[id] ?? [:])
        }
    }

    /// The series of each set, by the set's id with its language. Nil: the set has none, as the promos.
    private static let series: [String: String?] = [
        "en/base1": "Base",
        "en/me01": "Mega Evolution", "en/me02": "Mega Evolution", "en/me03": "Mega Evolution",
        "en/sm9": "Sun & Moon", "en/sm10": "Sun & Moon", "en/sm11": "Sun & Moon", "en/sm12": "Sun & Moon",
        "en/sv03.5": "Scarlet & Violet", "en/sv06": "Scarlet & Violet", "en/sv07": "Scarlet & Violet", "en/sv08": "Scarlet & Violet",
        "en/sv08.5": "Scarlet & Violet", "en/sv10": "Scarlet & Violet", "en/sv10.5w": "Scarlet & Violet",
        "en/svp": nil,
        "en/swsh6": "Sword & Shield", "en/swsh7": "Sword & Shield", "en/swsh10": "Sword & Shield", "en/swsh12.5gg": "Sword & Shield",
        "ja/SV2a": "Scarlet & Violet", "zh-tw/SV2a": "Scarlet & Violet",
        "en/moss1": "Moss", "ja/moss1": "Moss", "en/cove1": "Cove",
    ]

    /// The sets' names in other languages, by the set's id with its language.
    private static let setNames: [String: [String: String]] = [
        "ja/moss1": ["en": "Moss Hollow"],
        "ja/SV2a": ["en": "151"],
        "zh-tw/SV2a": ["en": "151"],
    ]

    /// The cards' names in other languages, by the card's id.
    private static let cardNames: [String: [String: String]] = [
        "ja/moss1-012": ["en": "Pebblit"],
        "ja/moss1-085": ["en": "Cindermaw"],
        "ja/SV2a-025": ["en": "Pikachu"],
        "zh-tw/SV2a-006": ["en": "Charizard ex"],
    ]

    /// Cards the server has no picture of.
    private static let withoutPictures: Set<String> = ["en/moss1-090", "ja/moss1-085", "en/cove1-071", "en/cove1-044"]

    private static let syllables = "ba be bi bo da de du fa fe go ka ki ko la le li lo ma me mi mo na ne no pa pe pi ra re ri ro sa se so ta te ti to va ve".split(separator: " ")

    /// When they came out, and how many cards they have.
    private static let released: [String: (day: String, cards: Int)] = [
        "en/base1": ("1999-01-09", 102),
        "en/me01": ("2025-09-26", 188),
        "en/me02": ("2025-11-14", 130),
        "en/me03": ("2026-03-27", 124),
        "en/sm10": ("2019-05-03", 235),
        "en/sm11": ("2019-08-02", 258),
        "en/sm12": ("2019-11-01", 271),
        "en/sm9": ("2019-01-31", 196),
        "en/sv03.5": ("2023-09-22", 207),
        "en/sv06": ("2024-05-24", 226),
        "en/sv07": ("2024-09-13", 175),
        "en/sv08": ("2024-11-08", 252),
        "en/sv08.5": ("2025-01-17", 180),
        "en/sv10": ("2025-05-30", 244),
        "en/sv10.5w": ("2025-07-17", 173),
        "en/svp": ("2023-03-31", 226),
        "en/swsh10": ("2022-05-27", 216),
        "en/swsh12.5gg": ("2023-01-20", 70),
        "en/swsh6": ("2021-06-18", 233),
        "en/swsh7": ("2021-08-27", 237),
        "ja/SV2a": ("2023-06-16", 210), "zh-tw/SV2a": ("2023-06-30", 210),
        "en/moss1": ("2025-03-14", 98), "ja/moss1": ("2025-01-24", 98), "en/cove1": ("2024-02-09", 74),
    ]

    /// Cards that don't exist: the same picture in three languages, and last one in Japanese that looks nearly the same. They are nobody's,
    /// and only in the card list for the screens that show cards with the picture of one that isn't known.
    public static let lookalikes: [CatalogSet] = {
        func set(_ language: String, _ name: String, _ cards: [(number: String, name: String)]) -> CatalogSet {
            CatalogSet(id: "\(language)/moss2", name: name, releaseDate: "2025-08-08", official: 120, cards: cards.map {
                SavedCard(id: "\(language)/moss2-\($0.number)", name: $0.name, number: "\($0.number)/120", setID: "moss2", setName: name, versions: ["holo"])
            }, series: "Moss", names: language == "en" ? [:] : ["en": "Moss Garden"])
        }
        return [
            set("en", "Moss Garden", [("041", "Fernox")]),
            set("ja", "苔の庭", [("041", "フェルノクス"), ("107", "フェルノクスex")]),
            set("zh-tw", "苔蘚花園", [("041", "菲諾狐")]),
        ]
    }()

    /// Cards of somebody else, to compare with in trade mode. They have prices, and aren't in the portfolio.
    /// - Parameter invented: only cards that don't exist, as in `database`.
    public static func otherCards(invented: Bool = false) -> [SavedCard] { (invented ? inventedOthers : others).map(\.card) }

    private static var others: [Sample] {
        [
            sample("swsh7-215", "Umbreon VMAX", "215/203", "Evolving Skies", "holo", 1, [price("holo", 1871.42, 500)]),
            sample("sm9-162", "Pikachu & Zekrom GX", "162/181", "Team Up", "normal", 1, [price("normal", 79.99, 14.99)]),
            sample("sm11-35", "Slowpoke & Psyduck GX", "35/236", "Unified Minds", "normal", 1, [price("normal", 68.41, 14.18)]),
            sample("swsh10-177", "Origin Forme Dialga V", "177/189", "Astral Radiance", "holo", 1, [price("holo", 41.69, 25)]),
            sample("swsh10-114", "Origin Forme Dialga VSTAR", "114/189", "Astral Radiance", "holo", 1, [price("holo", 1.94, 0.5)]),
            sample("sv06-194", "Wellspring Mask Ogerpon ex", "194/167", "Twilight Masquerade", "holo", 1, [price("holo", 3.49, 0.9)]),
            sample("sm9-161", "Magikarp & Wailord GX", "161/181", "Team Up", "normal", 1, [price("normal", 692.83, 149.99)]),
            sample("sm10-196", "Muk & Alolan Muk GX", "196/214", "Unbroken Bonds", "normal", 1, [price("normal", 21.77, 4)]),
            sample("swsh12.5gg-GG59", "Colress's Experiment", "#GG59", "Crown Zenith Galarian Gallery", "holo", 1, [price("holo", 3.79, 1.92)]),
            sample("sv08.5-173", "Janine's Secret Art", "173/131", "Prismatic Evolutions", "holo", 1, [price("holo", 23.31, 12.5)]),
            sample("me01-164", "Mega Kangaskhan ex", "164/132", "Mega Evolution", "holo", 1, [price("holo", 8.07, 3.49)]),
            sample("sm12-189", "Cynthia & Caitlin", "189/236", "Cosmic Eclipse", "normal", 1, [price("normal", 2.57, 0.09)]),
            sample("sm9-181", "Sabrina’s Suggestion", "181/181", "Team Up", "normal", 1, [], versions: ["normal"]),
            sample("swsh6-33", "Castform Rainy Form", "33/198", "Chilling Reign", "normal", 1,
                   [price("normal", 0.05, 0.02), price("reverse", 0.19, 0.04)]),
            sample("sv10-231", "Team Rocket's Mewtwo ex", "231/182", "Destined Rivals", "holo", 1, [price("holo", 435.23, 300)]),
        ]
    }

    /// Cards in other languages than English.
    static var asian: [Sample] {
        [
            // The same Pokémon with the same number as one in English.
            sample("SV2a-025", "ピカチュウ", "025/165", "ポケモンカード151", "normal", 2, [price("normal", 0.9, 0.2), price("reverse-masterball", 61.4, 38)], language: "ja"),
            // In Chinese nothing has a price.
            sample("SV2a-006", "噴火龍ex", "006/165", "寶可夢卡牌151", "holo", 1, [], language: "zh-tw", versions: ["holo"]),
        ]
    }

    /// Cards that don't exist: a slab beside copies that aren't graded, one that is alone, one copy, five in three versions and several conditions, 40, one that is only there with a stamp, a version that is neither in the card list nor has a
    /// price, a calculated price, and the same id in another language.
    static var invented: [Sample] {
        func moss(_ number: String, _ name: String, _ version: String, _ quantity: Int, _ prices: [VersionPrice], versions: [String]? = nil,
                  conditions: [String] = [], gradings: [Grading?] = []) -> Sample {
            sample("moss1-\(number)", name, "\(number)/098", "Moss Hollow", version, quantity, prices, versions: versions, conditions: conditions,
                   gradings: gradings)
        }
        let fernox = [price("normal", 4.2, 1.5), price("reverse", 11.35, 4), price("reverse-cosmos", 26.8, 12)]
        let tidepup = [price("normal", 0.35, 0.05), price("reverse", 1.1, 0.2)]
        let lantern = [price("holo", 18.9, 9)]
        let glade = [price("holo", 64.2, 30), price("reverse", 8.4, 3)]
        return [
            moss("012", "Pebblit", "normal", 1, [price("normal", 2.4, 0.8), price("reverse", 6.15, 2.5)], versions: ["normal", "reverse", "reverse-pokeball", "reverse-masterball"]),
            moss("034", "Fernox", "normal", 3, fernox, conditions: ["near-mint", "near-mint", "played"]),
            moss("034", "Fernox", "reverse", 1, fernox, conditions: ["excellent"]),
            moss("034", "Fernox", "reverse-cosmos", 1, fernox),
            moss("051", "Tidepup", "normal", 36, tidepup, conditions: Array(repeating: "near-mint", count: 6)),
            moss("051", "Tidepup", "reverse", 4, tidepup, conditions: Array(repeating: "near-mint", count: 4)),
            moss("063", "Brackenfly", "normal-snowflake", 1, [price("normal", 0.6, 0.2), price("normal-snowflake", 3.1, 1.2)], versions: ["normal", "reverse", "normal-snowflake"]),
            moss("077", "Lanternip", "holo", 1, lantern),
            moss("077", "Lanternip", "holo-moonlight-stamp", 1, lantern, versions: ["holo"]),
            moss("090", "Cindermaw", "holo", 1, [price("holo", 48.5, 22)], conditions: ["excellent"]),
            moss("095", "Gladewing", "holo", 4, glade, conditions: ["near-mint", "good", "", "near-mint"],
                 gradings: [nil, Grading(company: "psa", grade: "9", number: "00000123"), Grading(company: "cgc", grade: "pristine-10", number: "0000000456")]),
            moss("097", "Duskhorn", "holo", 1, [price("holo", 112, 60)], gradings: [Grading(company: "psa", grade: "10", number: "00000789")]),
            moss("096", "Solflare", "holo", 8, [price("holo", 55, 25)],
                 gradings: [Grading(company: "psa", grade: "10", number: "00001234"), Grading(company: "cgc", grade: "10", number: "0000001234"),
                            Grading(company: "bgs", grade: "9.5", number: "00012345"), Grading(company: "tag", grade: "10", number: "A0001234"),
                            Grading(company: "ace", grade: "9", number: "001234"), Grading(company: "ap", grade: "9.5", number: "012345"),
                            Grading(company: "moss", grade: "11", number: "0001"), Grading(company: "psa", grade: "8")]), // the last has no number
            moss("098", "Pikachu with a Very Long Name That Should Not Break the Label", "holo", 1, [price("holo", 12, 5)],
                 gradings: [Grading(company: "psa", grade: "9", number: "00005678")]),
            sample("moss1-085", "ヒトカゲ", "085/098", "コケの谷", "holo", 1, [price("holo", 9, 4)], language: "ja",
                   gradings: [Grading(company: "psa", grade: "10", number: "00009012")]),
            sample("moss1-012", "コイシ", "012/098", "コケの谷", "normal", 2, [price("normal", 1.3, 0.4)], language: "ja"),
        ]
    }

    private static var inventedOthers: [Sample] {
        func cove(_ number: String, _ name: String, _ version: String, _ prices: [VersionPrice]) -> Sample {
            sample("cove1-\(number)", name, "\(number)/074", "Ember Cove", version, 1, prices)
        }
        return [
            cove("071", "Thornyx", "holo", [price("holo", 31.75, 14)]),
            cove("044", "Glimmoth", "holo", [price("holo", 12.4, 5.5)]),
            cove("063", "Boulderoo", "normal", [price("normal", 3.6, 1.2), price("reverse", 7.9, 3)]),
            cove("027", "Skiffin", "normal", [price("normal", 0.8, 0.2)]),
            cove("008", "Emberling", "normal", [price("normal", 1.95, 0.6), price("reverse", 4.3, 1.5)]),
        ]
    }

    static var samples: [Sample] {
        let eevee = [price("normal", 0.07, 0.02), price("reverse", 0.22, 0.02),
                     price("reverse-pokeball", 1.58, 0.2), price("reverse-masterball", 6.7, 2.49),
                     price("reverse-cosmos", 2.63, 0.5)]
        return [
            // An older card with several versions, of which only some have a price.
            sample("base1-4", "Charizard", "4/102", "Base Set", "holo", 1,
                   [price("holo", 325.01, 60), price("holo-shadowless", 3096.21, 979)],
                   versions: ["holo", "holo-shadowless-1st-edition", "holo-shadowless", "holo-1999-2000-copyright"], conditions: ["excellent"]),
            sample("sm12-66", "Pikachu", "66/236", "Cosmic Eclipse", "normal", 1, [price("normal", 122.01, 30)]),
            sample("sv08.5-161", "Umbreon ex", "161/131", "Prismatic Evolutions", "holo", 1,
                   [price("holo", 1844.84, 690)]),
            sample("me02-125", "Mega Charizard X ex", "125/094", "Phantasmal Flames", "holo", 1,
                   [price("holo", 527.12, 299.99)], conditions: ["near-mint"]),
            sample("sv03.5-199", "Charizard ex", "199/165", "151", "holo", 1, [price("holo", 327.72, 198)]),
            sample("sv08-238", "Pikachu ex", "238/191", "Surging Sparks", "holo", 1,
                   [price("holo", 217.22, 145)]),
            sample("me01-178", "Mega Gardevoir ex", "178/132", "Mega Evolution", "holo", 1,
                   [price("holo", 165.26, 77.98)]),
            sample("svp-044", "Charmander", "044", "SVP Black Star Promos", "holo", 2,
                   [price("holo", 40.63, 20), price("holo-pokemon-center", 260.68, 185)], conditions: ["near-mint", "near-mint"]),
            sample("sv03.5-006", "Charizard ex", "006/165", "151", "holo", 2, [price("holo", 8.47, 3.45)], conditions: ["near-mint", "light-played"]),
            sample("sv08.5-074", "Eevee", "074/131", "Prismatic Evolutions", "reverse-masterball", 1, eevee),
            sample("sv08.5-074", "Eevee", "074/131", "Prismatic Evolutions", "normal", 4, eevee, conditions: ["near-mint", "near-mint", "played"]),
            sample("sv03.5-025", "Pikachu", "025/165", "151", "reverse", 3,
                   [price("normal", 0.18, 0.02), price("reverse", 1.2, 0.03)]),
            sample("sv07-001", "Venusaur ex", "001/142", "Stellar Crown", "holo", 1,
                   [price("holo", 1.5, 0.44), price("holo-set-logo", 4.93, 2.5)]),
            sample("sv10.5w-001", "Sewaddle", "001/086", "White Flare", "reverse", 2,
                   [price("normal", 0.03, 0.02), price("reverse", 0.28, 0.02)]),
            sample("me01-001", "Bulbasaur", "001/132", "Mega Evolution", "reverse", 2,
                   [price("normal", 0.07, 0.02), price("reverse", 0.24, 0.02)]),
            sample("me03-001", "Spinarak", "001/088", "Perfect Order", "normal", 5,
                   [price("normal", 0.03, 0.02), price("reverse", 0.07, 0.02)]),
        ]
    }
}

/// Numbers by chance, but the same from the same start.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
