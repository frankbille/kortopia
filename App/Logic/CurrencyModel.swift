import Foundation
import KortopiaKit
import Observation

/// Which currency prices are shown in: the one the user has chosen, or that of the phone's region, when there is a rate for it.
@Observable
final class CurrencyModel {
    /// A currency to choose.
    struct Offer: Identifiable, Equatable {
        let code: String
        let name: String
        var id: String { code }
    }

    /// What there is to say about the currency in the settings.
    enum Note: Equatable {
        case from(Day)
        case waiting
        /// No rate for the wanted currency, by its name as it is in a sentence.
        case missing(String)
    }

    private static let key = "currency"
    /// Nil: none have come.
    private(set) var rates: ExchangeRates?
    /// Nil: follows the phone's region.
    var choice: String? {
        // Not when it is only read: that would save a launch argument too.
        didSet { if choice != defaults?.string(forKey: Self.key) { defaults?.set(choice, forKey: Self.key) } }
    }
    /// Came while they were held.
    @ObservationIgnored private var waiting: ExchangeRates?
    @ObservationIgnored private var held = false
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let defaults: UserDefaults?

    init(catalog: Catalog, defaults: UserDefaults?) {
        (self.catalog, self.defaults) = (catalog, defaults)
        // One row, so that the first prices on the screen are in the right currency.
        rates = catalog.rates()
        choice = defaults?.string(forKey: Self.key)
    }

    /// After a sync brought other rates.
    func reload() async {
        let catalog = catalog
        let rates = await Task.detached(priority: .utility) { await catalog.currentRates() }.value
        guard let rates, rates != self.rates else { return waiting = nil }
        if held { waiting = rates } else { self.rates = rates }
    }

    /// Called with true for each card on the scanner, and false when there is none. New rates wait until it is gone: a longer price moves the
    /// buttons with the versions, just as somebody may be about to tap one. What the user chooses is seen at once all the same.
    func hold(_ hold: Bool) {
        held = hold
        if let waiting { rates = waiting }
        waiting = nil
    }

    func wanted(_ locale: Locale) -> String { choice ?? Self.regional(locale) }

    /// Euro, the currency that the prices come in, when there is no rate for the wanted one.
    func shown(_ locale: Locale) -> ShownCurrency { shown(wanted(locale)) }

    func priceText(_ locale: Locale) -> PriceText { PriceText(currency: shown(locale), locale: locale) }

    /// What following the region gives. Without rates, the one it will give.
    func automatic(_ locale: Locale) -> Offer {
        let code = Self.regional(locale)
        return offer(rates == nil ? code : shown(code).code, locale)
    }

    /// The ones to offer first, also without rates.
    func usual(_ locale: Locale) -> [Offer] { Self.usual.map { offer($0, locale) } }

    /// Every other currency that has a rate, by name.
    func others(_ locale: Locale) -> [Offer] {
        guard let rates else { return [] }
        return rates.rates.keys.filter { !Self.usual.contains($0) && rates.perEuro($0) != nil }.map { offer($0, locale) }
            .sorted { $0.name.compare($1.name, options: [.caseInsensitive, .numeric], locale: locale) == .orderedAscending }
    }

    /// Nil with euro, which needs no rates.
    func note(_ locale: Locale) -> Note? {
        let wanted = wanted(locale)
        guard wanted != "EUR" else { return nil }
        guard let rates else { return .waiting }
        return rates.perEuro(wanted) == nil ? .missing(locale.localizedString(forCurrencyCode: wanted) ?? wanted) : .from(rates.day)
    }

    /// For the row in the settings: before there are rates, the currency that is waited for.
    func title(_ locale: Locale) -> String { Self.name(rates == nil ? wanted(locale) : shown(locale).code, locale) }

    static func name(_ code: String, _ locale: Locale) -> String {
        guard let name = locale.localizedString(forCurrencyCode: code) else { return code }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    private static let usual = ["DKK", "EUR", "USD"]

    private static func regional(_ locale: Locale) -> String { locale.currency?.identifier ?? "EUR" }

    private func shown(_ code: String) -> ShownCurrency {
        rates?.perEuro(code).map { ShownCurrency(code: code, perEuro: $0) } ?? .euro
    }

    private func offer(_ code: String, _ locale: Locale) -> Offer { Offer(code: code, name: Self.name(code, locale)) }
}
