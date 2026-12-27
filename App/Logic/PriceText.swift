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

    static func euro(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String { money(value, "EUR", locale) }

    static var none: String { String(localized: "No price") }

    private static func money(_ value: Double, _ currency: String, _ locale: Locale) -> String {
        value.formatted(.currency(code: currency).locale(locale))
    }
}
