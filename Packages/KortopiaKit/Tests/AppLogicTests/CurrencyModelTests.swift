import Foundation
import KortopiaKit
import Observation
import Testing
import os
@testable import AppLogic

private let day = Day("2030-06-14")!
private let rates = ExchangeRates(day: day, rates: ["DKK": 7.5, "USD": 1.25, "SEK": 11, "GBP": 0.85, "JPY": 180])
private let english = Locale(identifier: "en_US"), danish = Locale(identifier: "da_DK")

private func catalog(_ stored: ExchangeRates? = rates) throws -> Catalog {
    let catalog = Catalog.inMemory()
    if let stored { try catalog.store(stored) }
    return catalog
}

/// Defaults of their own, which nothing else reads.
private func emptyDefaults() -> UserDefaults {
    let name = "CurrencyModelTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private func model(_ stored: ExchangeRates? = rates) throws -> CurrencyModel { CurrencyModel(catalog: try catalog(stored), defaults: nil) }

struct ShownCurrencies {
    /// The last ones are what iOS makes of a language that belongs to one country and a region that is another.
    @Test(arguments: [("da_DK", "DKK"), ("en_DK", "DKK"), ("en_US@rg=dkzzzz", "DKK"), ("en_GB@rg=dkzzzz", "DKK"), ("en_GL", "DKK"),
                      ("de_DE", "EUR"), ("da_DK@rg=dezzzz", "EUR"), ("en_US", "USD"), ("sv_SE", "SEK")])
    func followsTheRegion(locale: String, code: String) throws {
        #expect(try model().shown(Locale(identifier: locale)).code == code)
    }

    @Test func euroWhereTheRegionsCurrencyHasNoRate() throws {
        let vietnam = Locale(identifier: "vi_VN")
        let currency = try model()
        #expect(currency.wanted(vietnam) == "VND" && currency.shown(vietnam) == .euro)
        #expect(currency.automatic(vietnam).code == "EUR")
        #expect(currency.note(Locale(identifier: "da_VN")) == .missing("vietnamesisk dong"))
    }

    @Test(arguments: ["da_DK", "en_US", "sv_SE", "de_DE"])
    func euroBeforeThereAreRates(locale: String) throws {
        #expect(try model(nil).shown(Locale(identifier: locale)) == .euro)
    }

    @Test func kronerAsSoonAsTheRatesHaveCome() async throws {
        let catalog = try catalog(nil)
        let currency = CurrencyModel(catalog: catalog, defaults: nil)
        #expect(currency.priceText(danish).euro(100) == "100,00\u{a0}€")
        try catalog.store(rates)
        await currency.reload()
        #expect(currency.priceText(danish).euro(100) == "750,00\u{a0}kr.")
    }

    @Test func aChoiceWinsIsRememberedAndCanBeUndone() throws {
        let catalog = try catalog(), defaults = emptyDefaults()
        CurrencyModel(catalog: catalog, defaults: defaults).choice = "USD"
        let next = CurrencyModel(catalog: catalog, defaults: defaults)
        #expect(next.choice == "USD" && next.shown(danish) == ShownCurrency(code: "USD", perEuro: 1.25))
        next.choice = nil
        #expect(defaults.object(forKey: "currency") == nil)
        #expect(CurrencyModel(catalog: catalog, defaults: defaults).shown(danish).code == "DKK")
    }

    /// A launch argument is there to be read, but isn't the user's choice.
    @Test func whatIsOnlyReadIsNotSaved() throws {
        nonisolated final class Arguments: UserDefaults, @unchecked Sendable {
            var saved = 0
            override func string(forKey key: String) -> String? { "USD" }
            override func set(_ value: Any?, forKey key: String) { saved += 1 }
        }
        let defaults = Arguments(suiteName: "CurrencyModelTests-\(UUID().uuidString)")!
        let currency = CurrencyModel(catalog: try catalog(), defaults: defaults)
        #expect(currency.choice == "USD" && defaults.saved == 0)
        currency.choice = "SEK"
        #expect(defaults.saved == 1)
    }

    @Test func aChosenCurrencyThatGoesAwayIsEuroUntilItIsBack() async throws {
        let catalog = try catalog()
        let currency = CurrencyModel(catalog: catalog, defaults: nil)
        currency.choice = "SEK"
        try catalog.store(ExchangeRates(day: day, rates: ["DKK": 7.5]))
        await currency.reload()
        #expect(currency.shown(danish) == .euro && currency.choice == "SEK")
        #expect(currency.title(danish) == CurrencyModel.name("EUR", danish))
        try catalog.store(rates)
        await currency.reload()
        #expect(currency.shown(danish) == ShownCurrency(code: "SEK", perEuro: 11))
    }

    @Test func aChoiceMadeWithoutRatesTakesEffectWhenTheyCome() async throws {
        let catalog = try catalog(nil)
        let currency = CurrencyModel(catalog: catalog, defaults: nil)
        currency.choice = "USD"
        #expect(currency.shown(danish) == .euro)
        try catalog.store(rates)
        await currency.reload()
        #expect(currency.shown(danish).code == "USD")
    }

    @Test func newRatesWaitForTheCardOnTheScanner() async throws {
        let catalog = try catalog(nil)
        let currency = CurrencyModel(catalog: catalog, defaults: nil)
        currency.hold(true)
        try catalog.store(rates)
        await currency.reload()
        #expect(currency.shown(danish) == .euro)
        currency.hold(true) // the next card
        #expect(currency.shown(danish).perEuro == 7.5)
        try catalog.store(ExchangeRates(day: day, rates: ["DKK": 7.4, "USD": 1.2]))
        await currency.reload()
        currency.choice = "USD"
        #expect(currency.shown(danish) == ShownCurrency(code: "USD", perEuro: 1.25)) // what is chosen doesn't wait
        currency.hold(false)
        #expect(currency.shown(danish).perEuro == 1.2)
        try catalog.store(rates)
        await currency.reload()
        #expect(currency.shown(danish).perEuro == 1.25)
    }

    @Test func newRatesAndANewChoiceAreSeen() async throws {
        let catalog = try catalog(nil)
        let currency = CurrencyModel(catalog: catalog, defaults: nil)
        let changes = OSAllocatedUnfairLock(initialState: 0)
        func watch() {
            withObservationTracking { _ = currency.priceText(danish) } onChange: { changes.withLock { $0 += 1 } }
        }
        watch()
        try catalog.store(rates)
        await currency.reload()
        #expect(changes.withLock { $0 } == 1)
        watch()
        currency.choice = "USD"
        #expect(changes.withLock { $0 } == 2)
        watch()
        await currency.reload() // the same rates again
        #expect(changes.withLock { $0 } == 2)
    }
}

struct CurrencyChoices {
    @Test func theUsualOnesFirstAlsoWithoutRates() throws {
        for currency in [try model(), try model(nil)] {
            #expect(currency.usual(english).map(\.code) == ["DKK", "EUR", "USD"])
        }
        #expect(try model(nil).others(english).isEmpty)
    }

    @Test func theRestByNameAndNoneTwice() throws {
        let others = try model().others(english)
        #expect(others.map(\.name) == ["British Pound", "Japanese Yen", "Swedish Krona"])
        #expect(others.map(\.code) == ["GBP", "JPY", "SEK"])
    }

    @Test func namesInTheLanguageWithACapital() {
        #expect(CurrencyModel.name("DKK", danish) == "Dansk krone")
        #expect(CurrencyModel.name("DKK", english) == "Danish Krone")
    }

    @Test func whatThereIsToSayAboutIt() throws {
        let currency = try model()
        #expect(currency.note(danish) == .from(day))
        #expect(currency.note(Locale(identifier: "de_DE")) == nil)
        #expect(try model(nil).note(danish) == .waiting)
        currency.choice = "EUR"
        #expect(currency.note(danish) == nil)
    }

    @Test func theSettingsNameTheCurrencyThatIsShownOrWaitedFor() throws {
        #expect(try model().title(english) == "US Dollar")
        #expect(try model(nil).title(danish) == "Dansk krone")
        #expect(try model(nil).automatic(danish).code == "DKK")
        #expect(try model().title(Locale(identifier: "vi_VN")) == CurrencyModel.name("EUR", Locale(identifier: "vi_VN")))
    }

    /// Only the text is in another currency: what is added up and compared stays in euro.
    @Test func theOrderTheTotalsAndTheGraphDontFollowTheCurrency() throws {
        let catalog = try SampleData.catalog()
        let owned = portfolio(try SampleData.database(), catalog: catalog)
        owned.prices.load(owned.entries.map(\.card.id))
        let currency = CurrencyModel(catalog: catalog, defaults: nil)
        let days = SampleData.rates.day
        func seen() -> ([PortfolioEntry.ID], Portfolio.Totals, [ValueGraph.Point]) {
            let totals = owned.totals
            let graph = ValueGraph([PortfolioDay(day: days, value: 100, fromPrices: nil)], now: Int((totals.value * 100).rounded()), priceDay: days,
                                   today: Day(number: days.number + 1), period: .all) { _ in 0 }
            return (owned.list(.init(.value)).map(\.id), totals, graph.points)
        }
        currency.choice = "EUR"
        let euro = seen()
        for code in ["DKK", "USD", "JPY"] {
            currency.choice = code
            #expect(currency.shown(danish).code == code)
            #expect(seen() == euro)
        }
    }
}
