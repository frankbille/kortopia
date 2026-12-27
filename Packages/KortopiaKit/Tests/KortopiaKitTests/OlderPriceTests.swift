import Foundation
import Testing
@testable import KortopiaKit

/// Cards from before Scarlet & Violet, trimmed from TCGdex's answers.
@Suite struct OlderPriceDecodingTests {
    func decode(_ json: String) throws -> [VersionPrice] {
        try TCGdexPriceSource.decode(Data(json.utf8))
    }

    func variant(_ type: String, subtype: String? = nil, stamp: String? = nil, foil: String? = nil,
                 cardmarket: String? = nil, tcgplayer: String = "") -> String {
        var fields = [#""type": "\#(type)""#, #""size": "standard""#]
        if let subtype { fields.append(#""subtype": "\#(subtype)""#) }
        if let stamp { fields.append(#""stamp": ["\#(stamp)"]"#) }
        if let foil { fields.append(#""foil": "\#(foil)""#) }
        if cardmarket != nil || !tcgplayer.isEmpty {
            fields.append(#""pricing": {"cardmarket": {\#(cardmarket ?? "")}, "tcgplayer": {\#(tcgplayer)}}"#)
        }
        return "{\(fields.joined(separator: ", "))}"
    }

    func card(_ id: String, rarity: String = "Rare", _ variants: [String], pricing: String? = nil) -> String {
        let whole = pricing.map { #", "pricing": {\#($0)}"# } ?? ""
        return #"{"id": "\#(id)", "rarity": "\#(rarity)", "variants_detailed": [\#(variants.joined(separator: ", "))]\#(whole)}"#
    }

    func dollars(_ name: String, _ price: Double, product: Int) -> String {
        #""\#(name)": {"productId": \#(product), "marketPrice": \#(price)}"#
    }

    @Test func shadowlessEditionsShareAProduct() throws {
        let shadowless = #""idProduct": 660224, "trend": 3096"#
        #expect(try decode(card("base1-4", [
            variant("holo", subtype: "unlimited", cardmarket: #""idProduct": 273699, "trend": 325"#,
                    tcgplayer: dollars("holofoil", 1019, product: 42382)),
            variant("holo", subtype: "shadowless", stamp: "1st-edition", cardmarket: shadowless),
            variant("holo", subtype: "shadowless", cardmarket: shadowless),
            variant("holo", subtype: "1999-2000-copyright"),
        ])) == [
            VersionPrice(version: "holo", eur: 325, usd: 1019),
            VersionPrice(version: "holo-shadowless", eur: 3096),
        ])
    }

    @Test func theFirstEditionShowsItsOwnDollars() throws {
        let cardmarket = #""idProduct": 274409, "trend": 364.69"#
        let both = dollars("1st-edition-holofoil", 1300, product: 86903) + ","
            + dollars("unlimited-holofoil", 763, product: 86903)
        #expect(try decode(card("neo1-9", [
            variant("holo", cardmarket: cardmarket, tcgplayer: both),
            variant("holo", stamp: "1st-edition", cardmarket: cardmarket, tcgplayer: both),
        ])) == [
            VersionPrice(version: "holo", eur: 364.69, usd: 763),
            VersionPrice(version: "holo-1st-edition", usd: 1300),
        ])
    }

    @Test func aProductNamedOnTheFirstEditionAloneIsTheUnlimitedOnesToo() throws {
        let both = dollars("1st-edition-holofoil", 136, product: 87541) + ","
            + dollars("unlimited-holofoil", 38, product: 87541)
        let cardmarket = #""idProduct": 274145, "trend": 32"#
        #expect(try decode(card("gym1-9", [
            variant("holo", tcgplayer: both),
            variant("holo", stamp: "1st-edition", cardmarket: cardmarket, tcgplayer: both),
            variant("holo", stamp: "pre-release", cardmarket: cardmarket, tcgplayer: both),
        ])) == [
            VersionPrice(version: "holo", eur: 32, usd: 38),
            VersionPrice(version: "holo-1st-edition", usd: 136),
        ])
    }

    @Test func stampsAndFoilsNeverGetAnotherVersionsPrice() throws {
        let cardmarket = #""idProduct": 1, "trend": 5, "trend-holo": 8"#
        let both = dollars("holofoil", 4, product: 2) + "," + dollars("reverse-holofoil", 6, product: 2)
        #expect(try decode(card("hgss1-10", rarity: "Holo Rare", [
            variant("holo", foil: "cracked-ice", cardmarket: cardmarket, tcgplayer: both),
            variant("holo", cardmarket: cardmarket, tcgplayer: both),
            variant("reverse", cardmarket: cardmarket, tcgplayer: both),
            variant("reverse", foil: "league", cardmarket: cardmarket, tcgplayer: both),
            variant("holo", stamp: "staff", cardmarket: #""idProduct": 3, "trend": 50"#),
        ])) == [
            VersionPrice(version: "holo", eur: 5, usd: 4),
            VersionPrice(version: "reverse", eur: 8, usd: 6),
            VersionPrice(version: "holo-staff", eur: 50),
        ])
    }

    @Test(arguments: [("Rare", "normal"), ("Holo Rare", "holo")])
    func theRarityDecidesBetweenNormalAndHolo(rarity: String, owner: String) throws {
        let cardmarket = #""idProduct": 1, "trend": 100"#
        let rows = try decode(card("pop1-16", rarity: rarity, [
            variant("holo", cardmarket: cardmarket), variant("normal", cardmarket: cardmarket),
        ]))
        #expect(rows == [VersionPrice(version: owner, eur: 100)])
    }

    @Test func pricesForTheWholeCardWithAMislabelledFinish() throws {
        let json = card("xy1-1", [variant("normal")], pricing: """
        "cardmarket": {"idProduct": 281338, "trend": 8.9, "trend-holo": 4.37},
        "tcgplayer": {\(dollars("holofoil", 6.89, product: 90324))}
        """)
        #expect(try decode(json) == [VersionPrice(version: "normal", eur: 8.9, usd: 6.89)])
    }

    @Test func theSetLogoIsTheReverseOfTheLateExSets() throws {
        let json = card("ex12-1", [variant("holo"), variant("holo", stamp: "set-logo")], pricing: """
        "cardmarket": {"idProduct": 276878, "trend": 6, "trend-holo": 47},
        "tcgplayer": {\(dollars("holofoil", 77, product: 83468)), \(dollars("reverse-holofoil", 199, product: 83468))}
        """)
        #expect(try decode(json) == [
            VersionPrice(version: "holo", eur: 6, usd: 77),
            VersionPrice(version: "holo-set-logo", eur: 47, usd: 199),
        ])
    }

    @Test func aPriceIsUncertainWhenTheMarketsAreFarApart() {
        #expect(VersionPrice(version: "holo", eur: 4988, usd: 120).isUncertain)
        #expect(VersionPrice(version: "holo", eur: 2, usd: 30).isUncertain)
        #expect(!VersionPrice(version: "holo", eur: 325, usd: 1019).isUncertain)
        #expect(!VersionPrice(version: "normal", eur: 0.02, usd: 0.3).isUncertain)
        #expect(!VersionPrice(version: "normal", eur: 100).isUncertain)
    }

    @Test func subtypesAreInTheKeyExceptTheOrdinaryOnes() throws {
        let rows = try decode(card("sv01-001", [
            variant("normal", subtype: "blue-border", cardmarket: #""trend": 1"#),
            variant("reverse", subtype: "peelable-ditto", cardmarket: #""trend-holo": 2"#),
        ]))
        #expect(rows.map(\.version) == ["normal", "reverse-peelable-ditto"])
    }
}
