import Foundation
import KortopiaKit

/// The currency that prices in euro are shown in. They are stored, added up and compared in euro; only the text changes.
struct ShownCurrency: Equatable {
    let code: String
    let perEuro: Double

    static let euro = ShownCurrency(code: "EUR", perEuro: 1)
    /// Temporary: a fixed rate, good enough because the krone is pegged to the euro. Real exchange rates and a choice of currency
    /// replace it: https://github.com/frankbille/kortopia/issues/6
    static let krone = ShownCurrency(code: "DKK", perEuro: 7.47)

    /// Decided by the region of the phone, not by the language of the app.
    static func of(_ locale: Locale) -> ShownCurrency { locale.region == .denmark ? .krone : .euro }
}

enum PriceText {
    /// The euro price if there is one, in the currency it is shown in, else dollars. Nil without any price.
    static func amount(_ price: VersionPrice?, locale: Locale = .autoupdatingCurrent) -> String? {
        if let eur = price?.eur ?? price?.eurLow { return euro(eur, locale: locale) }
        return price?.usd.map { money($0, "USD", locale) }
    }

    static func text(_ prices: CardPrices?, version: String, locale: Locale = .autoupdatingCurrent) -> String {
        amount(prices?.prices.first { $0.version == version }, locale: locale) ?? none
    }

    /// Both prices of a version whose price is uncertain, else nil.
    static func uncertain(_ price: VersionPrice?, locale: Locale = .autoupdatingCurrent) -> (cardmarket: String, tcgplayer: String)? {
        guard let price, price.isUncertain, let eur = price.eur ?? price.eurLow, let usd = price.usd else { return nil }
        return (euro(eur, locale: locale), money(usd, "USD", locale))
    }

    /// An amount in euro, in the currency it is shown in.
    static func euro(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let currency = ShownCurrency.of(locale)
        return money(value * currency.perEuro, currency.code, locale)
    }

    static var none: String { String(localized: "No price") }

    private static func money(_ value: Double, _ currency: String, _ locale: Locale) -> String {
        value.formatted(.currency(code: currency).locale(locale))
    }
}
