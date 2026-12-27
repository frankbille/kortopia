import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

struct VersionNames {
    @Test(arguments: [
        ("normal", "Normal"), ("holo", "Holo"), ("reverse", "Reverse"), ("reverse-pokeball", "Poké Ball"),
        ("reverse-masterball", "Master Ball"), ("reverse-cosmos", "Cosmos"), ("holo-cosmos", "Cosmos"),
        ("normal-player-rewards-program", "Player Rewards"), ("holo-set-logo-staff", "Holo Set Logo Staff"),
        ("holo-pokemon-center", "Holo Pokémon Center"), ("normal-worlds-2024-top-thirty-two", "Worlds 2024 Top 32"),
        ("reverse-pokeball-professor-program", "Poké Ball Professor Program"), ("normal-trick-or-trade", "Trick or Trade"),
        ("normal-international-championship-europe-staff", "Europe Internationals Staff"), ("metal", "Metal"), ("", ""),
        ("holo-1st-edition", "1st Edition"), ("normal-1st-edition", "1st Edition"), ("holo-shadowless", "Shadowless"),
        ("holo-shadowless-1st-edition", "Shadowless 1st Edition"), ("normal-shadowless-red-cheek", "Red Cheeks"),
        ("normal-shadowless-red-cheek-1st-edition", "Red Cheeks 1st Edition"), ("holo-1999-2000-copyright", "1999–2000"),
        ("holo-cosmos-1999-copyright", "Cosmos 1999"), ("holo-missing-expansion-symbol", "No Set Symbol"),
        ("normal-no-e-reader", "No E\u{2011}Reader"), ("holo-poke-ball-league", "Holo Poké Ball League"),
        ("normal-pikachu-pokeball", "Pikachu Poké Ball"), ("normal-wotc", "WotC"), ("holo-mcdonalds", "Holo McDonald's"),
    ])
    func names(key: String, name: String) {
        #expect(VersionName.name(key) == name)
    }

    @Test func theOrdinaryVersionIsRecognisableAmongEditions() {
        #expect(VersionName.names(["holo", "holo-shadowless-1st-edition", "holo-shadowless", "holo-1999-2000-copyright"]) == [
            "holo": "Holo", "holo-shadowless-1st-edition": "Shadowless 1st Edition", "holo-shadowless": "Shadowless",
            "holo-1999-2000-copyright": "1999–2000",
        ])
        #expect(VersionName.names(["normal-1st-edition", "holo-1st-edition"])
            == ["normal-1st-edition": "Normal 1st Edition", "holo-1st-edition": "Holo 1st Edition"])
    }

    @Test func sameNamesOnOneCardAreToldApart() {
        let names = VersionName.names(["holo", "holo-cosmos", "reverse-cosmos"])
        #expect(names == ["holo": "Holo", "holo-cosmos": "Holo Cosmos", "reverse-cosmos": "Reverse Cosmos"])
    }
}

struct PriceTexts {
    let english = Locale(identifier: "en_US"), danish = Locale(identifier: "da_DK"), danishInGermany = Locale(identifier: "da_DE")

    @Test func euroBeforeDollars() {
        #expect(PriceText.amount(VersionPrice(version: "holo", eur: 2.5, usd: 9), locale: english) == "€2.50")
        #expect(PriceText.amount(VersionPrice(version: "holo", eurLow: 1, usd: 9), locale: english) == "€1.00")
        #expect(PriceText.amount(VersionPrice(version: "holo", usd: 9), locale: english) == "$9.00")
        #expect(PriceText.amount(VersionPrice(version: "holo", eur: 1234.5), locale: danishInGermany) == "1.234,50\u{a0}€")
    }

    /// The last ones are what iOS makes of a language that belongs to one country and a region that is another.
    @Test(arguments: ["da_DK", "en_DK", "en_US@rg=dkzzzz", "en_GB@rg=dkzzzz"])
    func kronerInDenmarkInAnyLanguage(locale: String) {
        let locale = Locale(identifier: locale)
        #expect(PriceText.amount(VersionPrice(version: "holo", eur: 100, usd: 9), locale: locale) == "747,00\u{a0}kr.")
        #expect(PriceText.amount(VersionPrice(version: "holo", eurLow: 1000), locale: locale) == "7.470,00\u{a0}kr.")
        #expect(PriceText.euro(0, locale: locale) == "0,00\u{a0}kr.")
    }

    @Test(arguments: ["da_DE", "en_DE", "da_DK@rg=dezzzz", "sv_SE", "nb_NO", "en_US"])
    func euroOutsideDenmarkInAnyLanguage(locale: String) {
        let locale = Locale(identifier: locale)
        #expect(ShownCurrency.of(locale) == .euro)
        #expect(PriceText.euro(100, locale: locale).contains("€"))
        #expect(PriceText.euro(100, locale: locale).contains("100"))
    }

    @Test func dollarsStayDollarsInDenmark() {
        #expect(PriceText.amount(VersionPrice(version: "holo", usd: 9), locale: danish) == "9,00\u{a0}US$")
    }

    @Test func uncertainIsDecidedFromTheOriginalPrices() throws {
        let both = try #require(PriceText.uncertain(VersionPrice(version: "holo", eur: 100, usd: 2), locale: danish))
        #expect(both.cardmarket == "747,00\u{a0}kr.")
        #expect(both.tcgplayer == "2,00\u{a0}US$")
        // In kroner these two would be far apart...
        #expect(PriceText.uncertain(VersionPrice(version: "holo", eur: 1, usd: 1), locale: danish) == nil)
        // ...and these two the same.
        #expect(PriceText.uncertain(VersionPrice(version: "holo", eur: 2, usd: 15), locale: danish) != nil)
        let abroad = try #require(PriceText.uncertain(VersionPrice(version: "holo", eur: 100, usd: 2), locale: english))
        #expect(abroad.cardmarket == "€100.00")
        #expect(abroad.tcgplayer == "$2.00")
    }

    @Test func noPrice() {
        #expect(PriceText.amount(VersionPrice(version: "holo"), locale: english) == nil)
        #expect(PriceText.text(nil, version: "holo") == "No price")
    }
}
