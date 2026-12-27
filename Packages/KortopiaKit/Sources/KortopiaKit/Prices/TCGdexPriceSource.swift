import Foundation

public protocol PriceSource: Sendable {
    /// The prices of each version of the card; empty when the source knows the card but has no prices.
    func prices(for cardID: String) async throws -> [VersionPrice]
}

public struct TCGdexPriceSource: PriceSource {
    private let transport: Transport

    public init() { transport = HTTP.transport }
    public init(transport: @escaping Transport) { self.transport = transport }

    public func prices(for cardID: String) async throws -> [VersionPrice] {
        let data = try await HTTP.get(try Self.url(for: cardID), using: transport)
        return try Self.decode(data)
    }

    static func url(for cardID: String) throws -> URL {
        let parts = cardID.split(separator: "/", maxSplits: 1).map(String.init)
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        guard parts.count == 2,
              let language = parts[0].addingPercentEncoding(withAllowedCharacters: allowed),
              let id = parts[1].addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://api.tcgdex.net/v2/\(language)/cards/\(id)")
        else { throw URLError(.badURL) }
        return url
    }

    // The rules below are those of `variant_prices` and `unswap_balls` in the scanner prototype's tcgdex.py.
    // The JSON is read field by field, so that one bad field doesn't lose the rest.

    static func decode(_ data: Data) throws -> [VersionPrice] {
        guard let card = try JSONSerialization.jsonObject(with: data) as? [String: Any], card["id"] is String
        else { throw URLError(.cannotParseResponse) }

        var rows: [VersionPrice] = []
        let variants = (card["variants_detailed"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        // The first Scarlet & Violet set only has prices for the card as a whole: one product, with its reverse version.
        // They count for those two; other patterns and stamps are products of their own, whose price is not known here.
        var whole = variants.contains { $0["pricing"] is [String: Any] } ? nil : card["pricing"] as? [String: Any]
        let wholeReverse = whole
        for variant in variants {
            if let size = variant["size"] as? String, size != "standard" { continue }
            let kind = (variant["type"] as? String)?.lowercased() ?? "normal"
            let foil = (variant["foil"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let stamps = (variant["stamp"] as? [Any] ?? []).compactMap { $0 as? String }
            var pricing = variant["pricing"] as? [String: Any]
            if foil == nil, stamps.isEmpty {
                if kind == "reverse" { pricing = pricing ?? wholeReverse } else if whole != nil { pricing = whole; whole = nil }
            }
            let cardmarket = pricing?["cardmarket"] as? [String: Any] ?? [:]
            let tcgplayer = pricing?["tcgplayer"] as? [String: Any] ?? [:]

            // Cardmarket keeps the reverse version of a product in the "-holo" fields.
            let suffixes = kind != "reverse" ? [""] : foil != nil ? ["-holo", ""] : ["-holo"]
            var eur: Double?, low: Double?
            for suffix in suffixes {
                eur = ["trend", "avg30", "avg"].lazy.compactMap { price(cardmarket[$0 + suffix]) }.first
                low = price(cardmarket["low" + suffix])
                if eur != nil { break }
            }

            let keys = switch kind {
            case "normal": ["normal"]
            case "holo": ["holofoil"]
            case "reverse": foil != nil ? ["reverse-holofoil", "holofoil"] : ["reverse-holofoil"]
            default: [kind]
            }
            let usd = keys.lazy.compactMap { price((tcgplayer[$0] as? [String: Any])?["marketPrice"]) }.first

            let version = ([kind] + [foil].compactMap { $0 } + stamps.filter { $0 != "30th-anniversary" })
                .joined(separator: "-").replacingOccurrences(of: " ", with: "-")
            if eur != nil || low != nil || usd != nil, !rows.contains(where: { $0.version == version }) {
                rows.append(VersionPrice(version: version, eur: eur, eurLow: low, usd: usd))
            }
        }
        return unswapBalls(rows)
    }

    /// 0 and null mean no price.
    private static func price(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, number.doubleValue != 0 else { return nil }
        return number.doubleValue
    }

    /// TCGdex has the Cardmarket ids of the two ball versions swapped on half of White Flare.
    /// Master Ball is always the rarer one, so if only the EUR prices say otherwise, swap those back.
    private static func unswapBalls(_ rows: [VersionPrice]) -> [VersionPrice] {
        var rows = rows
        guard let p = rows.firstIndex(where: { $0.version == "reverse-pokeball" }),
              let m = rows.firstIndex(where: { $0.version == "reverse-masterball" }),
              let pokeEUR = rows[p].eur, let masterEUR = rows[m].eur,
              let pokeUSD = rows[p].usd, let masterUSD = rows[m].usd,
              pokeEUR > masterEUR, pokeUSD < masterUSD
        else { return rows }
        let poke = rows[p]
        (rows[p].eur, rows[p].eurLow) = (rows[m].eur, rows[m].eurLow)
        (rows[m].eur, rows[m].eurLow) = (poke.eur, poke.eurLow)
        return rows
    }
}
