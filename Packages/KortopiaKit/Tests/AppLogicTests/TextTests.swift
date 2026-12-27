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
    ])
    func names(key: String, name: String) {
        #expect(VersionName.name(key) == name)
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
