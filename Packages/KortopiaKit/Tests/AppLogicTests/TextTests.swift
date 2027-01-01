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
    let english = inEuro("en_US")

    @Test func theTrendElseTheLowestOffer() {
        #expect(english.amount(VersionPrice(version: "holo", eur: 2.5, eurLow: 1)) == "€2.50")
        #expect(english.amount(VersionPrice(version: "holo", eurLow: 1)) == "€1.00")
        #expect(inEuro("da_DE").amount(VersionPrice(version: "holo", eur: 1234.5)) == "1.234,50\u{a0}€")
    }

    /// The currency is the one that is given, and the locale only says how it is written.
    @Test(arguments: ["da_DK", "en_DK"])
    func largeAmountsInKroner(locale: String) {
        let text = inKroner(locale)
        #expect(text.amount(VersionPrice(version: "holo", eur: 100)) == "747,00\u{a0}kr.")
        #expect(text.amount(VersionPrice(version: "holo", eurLow: 1000)) == "7.470,00\u{a0}kr.")
        #expect(text.euro(166_666.67) == "1.245.000,02\u{a0}kr.")
        #expect(text.euro(0) == "0,00\u{a0}kr.")
    }

    /// Only the whole amount is rounded: three cards of 0.01 at 7.47 are 0.22 kroner, although one of them is shown as 0.07.
    @Test func onlyTheSumIsConverted() {
        let text = inKroner("da_DK")
        #expect(text.euro(0.01) == "0,07\u{a0}kr.")
        #expect(text.euro(0.03) == "0,22\u{a0}kr.")
    }

    @Test func aYenHasNoDecimals() {
        let yen = PriceText(currency: ShownCurrency(code: "JPY", perEuro: 184), locale: Locale(identifier: "en_US"))
        #expect(yen.euro(12.34) == "¥2,271")
        #expect(yen.change(45) == "+¥83" && yen.change(-10_000) == "-¥18,400")
    }

    @Test func aChosenCurrencyIsWrittenAsTheLocaleDoes() {
        let dollars = PriceText(currency: ShownCurrency(code: "USD", perEuro: 1.17), locale: Locale(identifier: "da_DK"))
        #expect(dollars.euro(1000) == "1.170,00\u{a0}US$")
    }

    @Test func noPrice() {
        #expect(english.amount(VersionPrice(version: "holo")) == nil)
        #expect(english.amount(nil) == nil)
    }

    @Test func unknownIsNotTheSameAsNone() {
        let prices = CardPrices(cardID: "en/sv01-001", prices: [VersionPrice(version: "holo", eur: 2)])
        #expect(english.text(nil, version: "holo") == PriceText.unknown)
        #expect(PriceText.unknown != PriceText.none)
        #expect(english.text(CardPrices(cardID: "en/sv01-001", prices: []), version: "holo") == PriceText.none)
        #expect(english.text(prices, version: "normal") == PriceText.none)
        #expect(english.text(prices, version: "holo") == "€2.00")
    }

    @Test func aDayIsInUTC() throws {
        let day = try #require(PriceText.day("2026-12-28"))
        #expect(day == Date(timeIntervalSince1970: 1_798_416_000))
        #expect(PriceText.day("soon") == nil && PriceText.day(nil as String?) == nil)
        // The first and the last second of it are written alike.
        #expect(PriceText.day(day) == PriceText.day(day.addingTimeInterval(86_399)))
        #expect(PriceText.day(day) != PriceText.day(day.addingTimeInterval(86_400)))
    }
}

struct DifferenceTexts {
    private func text(_ code: String, _ perEuro: Double, _ a: Double, _ b: Double) -> String {
        let text = PriceText(currency: ShownCurrency(code: code, perEuro: perEuro), locale: Locale(identifier: "en_US"))
        return text.inShownCurrency(text.difference(a, b))
    }

    /// Each sum is rounded as it is shown, and then subtracted.
    @Test func theNumbersOnTheScreenAddUp() {
        // DKK 7.47 and DKK 7.55: a cent apart in euro.
        #expect(text("DKK", 7.47, 101, 100) == "DKK\u{a0}0.07")
        #expect(text("DKK", 7.47, 100, 101) == "-DKK\u{a0}0.07")
        #expect(text("EUR", 1, 1000, 999) == "€0.01")
        #expect(text("EUR", 1, 1234, 1234) == "€0.00")
        // ¥2 and ¥2, although the sums are ¥1.84 apart.
        #expect(text("JPY", 184, 1, 0) == "¥2")
        let yen = PriceText(currency: ShownCurrency(code: "JPY", perEuro: 184), locale: Locale(identifier: "da_DK"))
        #expect(yen.difference(101, 100) == 2 && yen.difference(1, 1) == 0)
        // 7.5447 and 7.47 are shown as 7.54 and 7.47.
        let krone = PriceText(currency: AppLogicTests.krone, locale: Locale(identifier: "da_DK"))
        #expect((krone.difference(101, 100) * 100).rounded() == 7)
    }
}

struct ChangeTexts {
    let english = inEuro("en_US"), danish = inKroner("da_DK")

    /// In cents of euro: 13.38 and 13.39 euro are just below and above 100 kroner.
    @Test(arguments: [
        (45, "+€0.45", "+3,36\u{a0}kr."), (-45, "-€0.45", "-3,36\u{a0}kr."), (1338, "+€13.38", "+99,95\u{a0}kr."),
        (1339, "+€13.39", "+100\u{a0}kr."), (9999, "+€99.99", "+747\u{a0}kr."), (-10_000, "-€100", "-747\u{a0}kr."),
        (31_200, "+€312", "+2.331\u{a0}kr."), (0, "€0.00", "0,00\u{a0}kr."),
    ])
    func aChangeHasASignAndNoDecimalsFromAHundred(cents: Int, inEnglish: String, inDanish: String) {
        #expect(english.change(cents) == inEnglish)
        #expect(danish.change(cents) == inDanish)
    }

    @Test(arguments: [
        (0.0006, "0.1%", "0,1"), (0.05, "5.0%", "5,0"), (-0.05, "5.0%", "5,0"), (0.0994, "9.9%", "9,9"), (0.0996, "10%", "10"),
        (-0.256, "26%", "26"), (9, "900%", "900"),
    ])
    func aPercentHasNoSignAndOneDecimalBelowTen(share: Double, inEnglish: String, inDanish: String) {
        #expect(PriceText.percent(share, locale: english.locale) == inEnglish)
        #expect(PriceText.percent(share, locale: danish.locale) == inDanish + "\u{a0}%")
    }

    @Test func noPercentThatWouldBeZero() {
        #expect(PriceText.percent(nil) == nil && PriceText.percent(0) == nil && PriceText.percent(-0.0005) == nil)
    }

    @Test func voiceOverSaysTheSignInWords() {
        #expect(english.spokenChange(31_200) == "plus €312" && english.spokenChange(-45) == "minus €0.45")
        #expect(english.spokenChange(0) == "€0.00" && danish.spokenChange(-45) == "minus 3,36\u{a0}kr.")
    }

    @Test func centsInTheShownCurrency() {
        #expect(english.shown(1234) == 12.34)
        #expect(abs(danish.shown(1000) - 74.7) < 1e-9)
        #expect(english.inShownCurrency(12.34) == "€12.34")
        #expect(danish.inShownCurrency(12.34) == "12,34\u{a0}kr.")
    }
}
