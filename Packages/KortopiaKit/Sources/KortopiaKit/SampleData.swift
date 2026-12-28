import Foundation

/// An in-memory portfolio with prices, for previews and the app's `-preview` mode. Needs no network.
/// Cards, image addresses and prices are from TCGdex, December 2026.
public enum SampleData {
    public static func database() throws -> PortfolioDatabase {
        let database = try PortfolioDatabase.inMemory()
        let now = Date()
        for (index, sample) in samples.enumerated() {
            let added = now.addingTimeInterval(TimeInterval(-index * 86_400))
            try database.restore(PortfolioEntry(card: sample.card, version: sample.version, quantity: sample.quantity,
                                                addedAt: added, updatedAt: added))
            try database.store(CardPrices(cardID: sample.card.id, fetchedAt: now, prices: sample.prices))
        }
        for (ref, prices) in missing {
            try database.store(CardPrices(cardID: "en/\(ref)", fetchedAt: now, prices: prices))
        }
        return database
    }

    /// Prices of cards of 151 that the sample doesn't own, so that the set screen shows some.
    static var missing: [(String, [VersionPrice])] {
        func both(_ normal: (Double, Double, Double), _ reverse: (Double, Double, Double)) -> [VersionPrice] {
            [price("normal", normal.0, normal.1, normal.2), price("reverse", reverse.0, reverse.1, reverse.2)]
        }
        return [
            ("sv03.5-001", both((0.14, 0.02, 0.27), (0.38, 0.05, 0.5))),
            ("sv03.5-002", both((0.19, 0.02, 0.27), (0.5, 0.02, 0.48))),
            ("sv03.5-003", [price("holo", 2.51, 0.6, 1.01)]),
            ("sv03.5-004", both((0.13, 0.02, 0.21), (0.5, 0.02, 0.43))),
            ("sv03.5-005", both((0.14, 0.02, 0.25), (0.45, 0.02, 0.35))),
            ("sv03.5-007", both((0.16, 0.02, 0.22), (0.45, 0.02, 0.4))),
            ("sv03.5-009", [price("holo", 3.17, 1, 2.46)]),
            ("sv03.5-151", [price("holo", 7.58, 2.9, 7.35)]),
        ]
    }

    struct Sample {
        var card: SavedCard
        var version: String
        var quantity: Int
        var prices: [VersionPrice]
    }

    private static func sample(_ ref: String, _ name: String, _ number: String, _ setName: String,
                               _ version: String, _ quantity: Int, _ prices: [VersionPrice],
                               versions: [String]? = nil) -> Sample {
        let parts = ref.split(separator: "-").map(String.init)
        let (setID, localID) = (parts[0], parts[1])
        let series = setID.hasPrefix("base") ? "base" : String(setID.prefix(2))
        return Sample(card: SavedCard(id: "en/\(ref)", name: name, number: number, setID: setID, setName: setName,
                                      image: "https://assets.tcgdex.net/en/\(series)/\(setID)/\(localID)",
                                      versions: versions ?? prices.map(\.version)),
                      version: version, quantity: quantity, prices: prices)
    }

    private static func price(_ version: String, _ eur: Double, _ low: Double, _ usd: Double? = nil) -> VersionPrice {
        VersionPrice(version: version, eur: eur, eurLow: low, usd: usd)
    }

    static var samples: [Sample] {
        let eevee = [price("normal", 0.07, 0.02, 0.25), price("reverse", 0.22, 0.02, 0.31),
                     price("reverse-pokeball", 1.58, 0.2, 1.12), price("reverse-masterball", 6.7, 2.49, 9.16),
                     price("reverse-cosmos", 2.63, 0.5)]
        return [
            // An older card with several versions, of which only some have a price.
            sample("base1-4", "Charizard", "4/102", "Base Set", "holo", 1,
                   [price("holo", 325.01, 60, 1019.67), price("holo-shadowless", 3096.21, 979)],
                   versions: ["holo", "holo-shadowless-1st-edition", "holo-shadowless", "holo-1999-2000-copyright"]),
            // Cardmarket and TCGplayer are far apart: the price is uncertain.
            sample("sm12-66", "Pikachu", "66/236", "Cosmic Eclipse", "normal", 1, [price("normal", 122.01, 30, 1.64)]),
            sample("sv08.5-161", "Umbreon ex", "161/131", "Prismatic Evolutions", "holo", 1,
                   [price("holo", 1844.84, 690, 1011.54)]),
            sample("me02-125", "Mega Charizard X ex", "125/094", "Phantasmal Flames", "holo", 1,
                   [price("holo", 527.12, 299.99, 505.37)]),
            sample("sv03.5-199", "Charizard ex", "199/165", "151", "holo", 1, [price("holo", 327.72, 198, 305.19)]),
            sample("sv08-238", "Pikachu ex", "238/191", "Surging Sparks", "holo", 1,
                   [price("holo", 217.22, 145, 206.01)]),
            sample("me01-178", "Mega Gardevoir ex", "178/132", "Mega Evolution", "holo", 1,
                   [price("holo", 165.26, 77.98, 139.62)]),
            sample("svp-044", "Charmander", "044", "SVP Black Star Promos", "holo", 2,
                   [price("holo", 40.63, 20, 51.64), price("holo-pokemon-center", 260.68, 185, 167.13)]),
            sample("sv03.5-006", "Charizard ex", "006/165", "151", "holo", 2, [price("holo", 8.47, 3.45, 8.74)]),
            sample("sv08.5-074", "Eevee", "074/131", "Prismatic Evolutions", "reverse-masterball", 1, eevee),
            sample("sv08.5-074", "Eevee", "074/131", "Prismatic Evolutions", "normal", 4, eevee),
            sample("sv03.5-025", "Pikachu", "025/165", "151", "reverse", 3,
                   [price("normal", 0.18, 0.02, 0.28), price("reverse", 1.2, 0.03, 0.6)]),
            sample("sv07-001", "Venusaur ex", "001/142", "Stellar Crown", "holo", 1,
                   [price("holo", 1.5, 0.44, 1.77), price("holo-set-logo", 4.93, 2.5)]),
            sample("sv10.5w-001", "Sewaddle", "001/086", "White Flare", "reverse", 2,
                   [price("normal", 0.03, 0.02, 0.16), price("reverse", 0.28, 0.02, 0.2)]),
            sample("me01-001", "Bulbasaur", "001/132", "Mega Evolution", "reverse", 2,
                   [price("normal", 0.07, 0.02, 0.17), price("reverse", 0.24, 0.02, 0.31)]),
            sample("me03-001", "Spinarak", "001/088", "Perfect Order", "normal", 5,
                   [price("normal", 0.03, 0.02, 0.06), price("reverse", 0.07, 0.02, 0.14)]),
        ]
    }
}
