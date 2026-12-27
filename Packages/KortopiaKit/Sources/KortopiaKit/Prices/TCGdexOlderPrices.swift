import Foundation

// Cards from before Scarlet & Violet have editions and many stamped printings, and TCGdex often hands several
// of them the same Cardmarket or TCGplayer product. A wrong price is worse than none, so of the versions that
// would show the same price only the most ordinary one does.

extension TCGdexPriceSource {
    static func decodeOlder(_ card: [String: Any], _ all: [Variant]) -> [VersionPrice] {
        var keys = Set<String>()
        let variants = all.filter { keys.insert($0.key).inserted }
        let cardPricing = variants.contains { $0.pricing != nil } ? nil : card["pricing"] as? [String: Any]
        let id = card["id"] as? String ?? ""
        // In the later EX sets the reverse version is listed as a normal or holo one with the set's logo.
        let logoIsReverse = id.hasPrefix("ex") && id.dropFirst(2).first?.isNumber == true
            && !variants.contains { $0.kind == "reverse" }

        var printings = variants.map { variant in
            let logo = variant.stamps == ["set-logo"]
                && (variant.kind == "reverse" ? !variants.contains { $0.kind == "reverse" && $0.stamps.isEmpty }
                                              : logoIsReverse)
            let firstEdition = variant.stamps.contains("1st-edition")
            let others = variant.stamps.filter { $0 != "1st-edition" && !(logo && $0 == "set-logo") }
            let plain = variant.foil == nil && others.isEmpty
                && [nil, "shadowless", "shadowless-red-cheek"].contains(variant.subtype)
            var pricing = variant.pricing
            // Prices for the card as a whole are those of its ordinary printing, or of its only one.
            if let cardPricing, (plain && variant.subtype == nil) || variants.count == 1 { pricing = cardPricing }
            return Printing(variant: variant, reverse: logo || variant.kind == "reverse",
                            firstEdition: firstEdition, special: !plain, others: others, pricing: pricing)
        }
        shareWithUnlimited(&printings)

        // A card with one plain finish has that one, whatever TCGplayer calls it.
        let finishes = Set(printings.filter { !$0.special && !$0.reverse }.map(\.variant.kind))
        let holoRarity = (card["rarity"] as? String)?.localizedCaseInsensitiveContains("holo") == true

        var rows: [VersionPrice] = []
        var euroOwner: [String: Int] = [:], dollarOwner: [String: Int] = [:]
        var euroGroup: [String?] = [], dollarGroup: [String?] = []
        // Lower is more ordinary.
        func rank(_ index: Int) -> (Int, Int, Int) {
            let printing = printings[index]
            return (printing.special ? 2 : printing.firstEdition ? 1 : 0,
                    printing.others.count + (printing.variant.subtype == nil ? 0 : 1),
                    (printing.variant.kind == "holo") == holoRarity ? 0 : 1)
        }
        func claim(_ group: String?, for index: Int, in owners: inout [String: Int]) {
            guard let group else { return }
            if let owner = owners[group], rank(owner) <= rank(index) { return }
            owners[group] = index
        }

        for (index, printing) in printings.enumerated() {
            let kind = printing.reverse ? "reverse" : printing.variant.kind
            let foiled = printing.variant.foil != nil
            let euro = euro(printing.pricing, reverse: printing.reverse, foiled: foiled)
            let cardmarket = printing.pricing?["cardmarket"] as? [String: Any]
            // Without a product id, only the card's own prices are known to be shared.
            let unnamed = cardPricing == nil ? "version \(index)" : "card"
            let hasEuro = euro.trend != nil || euro.low != nil
            euroGroup.append(hasEuro ? "\(cardmarket?["idProduct"] ?? unnamed)\(euro.column)" : nil)

            var names = dollarKeys(kind, foiled: foiled)
            let single = variants.count == 1
                || (!printing.special && !printing.reverse && finishes == [printing.variant.kind])
            if single, kind == "normal" || kind == "holo" { names.append(kind == "normal" ? "holofoil" : "normal") }
            if printing.firstEdition {
                names = names.compactMap { ["normal": "1st-edition", "holofoil": "1st-edition-holofoil"][$0] }
            } else {
                names = names.flatMap { name in
                    ["normal": ["unlimited", name], "holofoil": ["unlimited-holofoil", name]][name] ?? [name]
                }
            }
            let tcgplayer = printing.pricing?["tcgplayer"] as? [String: Any] ?? [:]
            let dollar = names.lazy.compactMap { name -> (usd: Double, group: String)? in
                guard let entry = tcgplayer[name] as? [String: Any], let usd = price(entry["marketPrice"]) else { return nil }
                return (usd, "\(entry["productId"] ?? unnamed) \(name)")
            }.first
            dollarGroup.append(dollar?.group)

            claim(euroGroup[index], for: index, in: &euroOwner)
            claim(dollarGroup[index], for: index, in: &dollarOwner)
            rows.append(VersionPrice(version: printing.variant.key, eur: euro.trend, eurLow: euro.low, usd: dollar?.usd))
        }

        for index in rows.indices {
            if let group = euroGroup[index], euroOwner[group] != index { (rows[index].eur, rows[index].eurLow) = (nil, nil) }
            if let group = dollarGroup[index], dollarOwner[group] != index { rows[index].usd = nil }
        }
        return rows.filter { $0.eur != nil || $0.eurLow != nil || $0.usd != nil }
    }

    /// Cardmarket mostly has one product for both editions, and its price is that of the unlimited one, which
    /// sells far more. Where TCGdex names the product on the 1st edition alone, it is the unlimited one's too.
    private static func shareWithUnlimited(_ printings: inout [Printing]) {
        func product(_ printing: Printing) -> Any? {
            (printing.pricing?["cardmarket"] as? [String: Any])?["idProduct"]
        }
        for index in printings.indices where !printings[index].firstEdition && product(printings[index]) == nil {
            let unlimited = printings[index]
            guard let first = printings.first(where: {
                $0.firstEdition && $0.others == unlimited.others && $0.variant.kind == unlimited.variant.kind
                    && $0.variant.foil == unlimited.variant.foil && $0.variant.subtype == unlimited.variant.subtype
            }), product(first) != nil else { continue }
            var pricing = unlimited.pricing ?? [:]
            pricing["cardmarket"] = first.pricing?["cardmarket"]
            printings[index].pricing = pricing
        }
    }

    private struct Printing {
        let variant: Variant
        let reverse: Bool
        let firstEdition: Bool
        /// A stamp, foil or misprint of its own: it never gets another version's price.
        let special: Bool
        /// The stamps that make it special.
        let others: [String]
        var pricing: [String: Any]?
    }
}
