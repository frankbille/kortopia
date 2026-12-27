import Foundation
import KortopiaKit

enum PriceText {
    /// Euro if there is a price in euro, else dollars. Nil without any price.
    static func amount(_ price: VersionPrice?, locale: Locale = .autoupdatingCurrent) -> String? {
        if let eur = price?.eur ?? price?.eurLow { return euro(eur, locale: locale) }
        return price?.usd.map { money($0, "USD", locale) }
    }

    static func text(_ prices: CardPrices?, version: String, locale: Locale = .autoupdatingCurrent) -> String {
        amount(prices?.prices.first { $0.version == version }, locale: locale) ?? none
    }

    /// Both prices of a version whose price is uncertain, else nil.
    static func uncertain(_ price: VersionPrice?, locale: Locale = .autoupdatingCurrent) -> (euro: String, dollars: String)? {
        guard let price, price.isUncertain, let eur = price.eur ?? price.eurLow, let usd = price.usd else { return nil }
        return (euro(eur, locale: locale), money(usd, "USD", locale))
    }

    static func euro(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String { money(value, "EUR", locale) }

    static var none: String { String(localized: "No price") }

    private static func money(_ value: Double, _ currency: String, _ locale: Locale) -> String {
        value.formatted(.currency(code: currency).locale(locale))
    }
}
