import Foundation
import KortopiaKit

/// The currency that prices in euro are shown in. They are stored, added up and compared in euro; only the text changes.
struct ShownCurrency: Equatable {
    let code: String
    let perEuro: Double

    static let euro = ShownCurrency(code: "EUR", perEuro: 1)
    /// Temporary: a fixed rate, good enough because the krone is pegged to the euro. Real exchange rates and a choice of currency
    /// replace it: https://github.com/frankbille/kortopia/issues/32
    static let krone = ShownCurrency(code: "DKK", perEuro: 7.47)

    /// Decided by the region of the phone, not by the language of the app.
    static func of(_ locale: Locale) -> ShownCurrency { locale.region == .denmark ? .krone : .euro }
}

enum PriceText {
    /// In the currency it is shown in. Nil without a price.
    static func amount(_ price: VersionPrice?, locale: Locale = .autoupdatingCurrent) -> String? {
        price?.value.map { euro($0, locale: locale) }
    }

    /// - Parameter prices: nil when they haven't come yet.
    static func text(_ prices: CardPrices?, version: String, locale: Locale = .autoupdatingCurrent) -> String {
        guard let prices else { return unknown }
        return amount(prices.prices.first { $0.version == version }, locale: locale) ?? none
    }

    /// An amount in euro, in the currency it is shown in.
    static func euro(_ value: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let currency = ShownCurrency.of(locale)
        return (value * currency.perEuro).formatted(.currency(code: currency.code).locale(locale))
    }

    /// The day in UTC, wherever the phone is.
    static func day(_ text: String?) -> Date? { text.flatMap { try? Date($0, strategy: .iso8601.year().month().day()) } }

    static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return date.formatted(Date.FormatStyle(date: .long, time: .omitted, calendar: calendar, timeZone: .gmt))
    }

    static var none: String { String(localized: "No price") }
    static let unknown = "–"
}
