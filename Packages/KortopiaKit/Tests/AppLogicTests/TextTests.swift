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
    let english = Locale(identifier: "en_US"), danish = Locale(identifier: "da_DK")

    @Test func euroBeforeDollars() {
        #expect(PriceText.amount(VersionPrice(version: "holo", eur: 2.5, usd: 9), locale: english) == "€2.50")
        #expect(PriceText.amount(VersionPrice(version: "holo", eurLow: 1, usd: 9), locale: english) == "€1.00")
        #expect(PriceText.amount(VersionPrice(version: "holo", usd: 9), locale: english) == "$9.00")
        #expect(PriceText.amount(VersionPrice(version: "holo", eur: 1234.5), locale: danish) == "1.234,50\u{a0}€")
    }

    @Test func noPrice() {
        #expect(PriceText.amount(VersionPrice(version: "holo"), locale: english) == nil)
        #expect(PriceText.text(nil, version: "holo") == "No price")
    }
}
