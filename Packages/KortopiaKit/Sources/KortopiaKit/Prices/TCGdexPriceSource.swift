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

    // Scarlet & Violet and Mega Evolution follow the rules of `variant_prices` and `unswap_balls` in the scanner
    // prototype's tcgdex.py. Older cards have editions and share products, see `decodeOlder`.
    // The JSON is read field by field, so that one bad field doesn't lose the rest.

    static func decode(_ data: Data) throws -> [VersionPrice] {
        guard let card = try JSONSerialization.jsonObject(with: data) as? [String: Any], let id = card["id"] as? String
        else { throw URLError(.cannotParseResponse) }

        let variants = (card["variants_detailed"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
            .filter { ($0["size"] as? String ?? "standard") == "standard" }
            .map(Variant.init)
        return isModern(id) ? unswapBalls(decodeModern(card, variants)) : decodeOlder(card, variants)
    }

    /// The sets the app had before the older ones: their prices are worked out as they always were.
    private static func isModern(_ id: String) -> Bool {
        ["sv", "me", "mfb-", "30th-"].contains { id.hasPrefix($0) }
    }

    /// One printing of a card, as TCGdex lists it in `variants_detailed`.
    struct Variant {
        let kind: String
        let foil: String?
        /// Nil for the ordinary printing: "unlimited" and "blue-border" say nothing.
        let subtype: String?
        /// Without "30th-anniversary", which every card of that year carries.
        let stamps: [String]
        let pricing: [String: Any]?

        init(_ json: [String: Any]) {
            kind = (json["type"] as? String)?.lowercased() ?? "normal"
            foil = (json["foil"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            subtype = (json["subtype"] as? String).flatMap { ["", "unlimited", "blue-border"].contains($0) ? nil : $0 }
            stamps = (json["stamp"] as? [Any] ?? []).compactMap { $0 as? String }.filter { $0 != "30th-anniversary" }
            pricing = json["pricing"] as? [String: Any]
        }

        /// The same key as the scanner's card list has.
        var key: String {
            ([kind] + [foil, subtype].compactMap { $0 } + stamps)
                .joined(separator: "-").replacingOccurrences(of: " ", with: "-")
        }
    }

    private static func decodeModern(_ card: [String: Any], _ variants: [Variant]) -> [VersionPrice] {
        var rows: [VersionPrice] = []
        // The first Scarlet & Violet set only has prices for the card as a whole: one product, with its reverse version.
        // They count for those two; other patterns and stamps are products of their own, whose price is not known here.
        var whole = variants.contains { $0.pricing != nil } ? nil : card["pricing"] as? [String: Any]
        let wholeReverse = whole
        for variant in variants {
            let kind = variant.kind
            var pricing = variant.pricing
            if variant.foil == nil, variant.stamps.isEmpty {
                if kind == "reverse" { pricing = pricing ?? wholeReverse } else if whole != nil { pricing = whole; whole = nil }
            }
            let tcgplayer = pricing?["tcgplayer"] as? [String: Any] ?? [:]
            let euro = euro(pricing, reverse: kind == "reverse", foiled: variant.foil != nil)
            let usd = dollarKeys(kind, foiled: variant.foil != nil).lazy
                .compactMap { price((tcgplayer[$0] as? [String: Any])?["marketPrice"]) }.first
            let version = variant.key
            if euro.trend != nil || euro.low != nil || usd != nil, !rows.contains(where: { $0.version == version }) {
                rows.append(VersionPrice(version: version, eur: euro.trend, eurLow: euro.low, usd: usd))
            }
        }
        return rows
    }

    /// Cardmarket keeps the reverse version of a product in the "-holo" fields. `column` is the suffix that was used.
    static func euro(_ pricing: [String: Any]?, reverse: Bool, foiled: Bool) -> (trend: Double?, low: Double?, column: String) {
        let cardmarket = pricing?["cardmarket"] as? [String: Any] ?? [:]
        let suffixes = !reverse ? [""] : foiled ? ["-holo", ""] : ["-holo"]
        var trend: Double?, low: Double?, column = suffixes[0]
        for suffix in suffixes {
            column = suffix
            trend = ["trend", "avg30", "avg"].lazy.compactMap { price(cardmarket[$0 + suffix]) }.first
            low = price(cardmarket["low" + suffix])
            if trend != nil { break }
        }
        return (trend, low, column)
    }

    /// TCGplayer's names for a finish.
    static func dollarKeys(_ kind: String, foiled: Bool) -> [String] {
        switch kind {
        case "normal": ["normal"]
        case "holo": ["holofoil"]
        case "reverse": foiled ? ["reverse-holofoil", "holofoil"] : ["reverse-holofoil"]
        default: [kind]
        }
    }

    /// 0 and null mean no price.
    static func price(_ value: Any?) -> Double? {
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
