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
        inShownCurrency(value * ShownCurrency.of(locale).perEuro, locale: locale)
    }

    /// An amount that is in the currency it is shown in already.
    static func inShownCurrency(_ amount: Double, locale: Locale = .autoupdatingCurrent) -> String {
        amount.formatted(.currency(code: ShownCurrency.of(locale).code).locale(locale))
    }

    /// For the amounts beside a graph.
    static var whole: FloatingPointFormatStyle<Double>.Currency {
        .currency(code: ShownCurrency.of(.autoupdatingCurrent).code).precision(.fractionLength(0...2))
    }

    /// Cents in euro as an amount in the currency it is shown in, to draw with.
    static func shown(_ cents: Int, locale: Locale = .autoupdatingCurrent) -> Double { Double(cents) / 100 * ShownCurrency.of(locale).perEuro }

    /// How much a value has changed, in cents: "+€312" or "-€0.45". Large amounts are whole.
    static func change(_ cents: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let amount = shown(cents, locale: locale)
        return amount.formatted(.currency(code: ShownCurrency.of(locale).code).sign(strategy: .always(showZero: false))
            .precision(.fractionLength(abs(amount) < 100 ? 2 : 0)).locale(locale))
    }

    /// The same as VoiceOver says it, as it may pass over a sign.
    static func spokenChange(_ cents: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let amount = change(abs(cents), locale: locale).replacing("+", with: "")
        return cents == 0 ? amount : cents > 0 ? String(localized: "plus \(amount)") : String(localized: "minus \(amount)")
    }

    /// The part of the value that prices were behind, without a sign: the amount beside it has one. Nil when it is too small to be anything but 0.
    static func percent(_ share: Double?, locale: Locale = .autoupdatingCurrent) -> String? {
        guard let share, abs(share) > 0.0005 else { return nil }
        return abs(share).formatted(.percent.precision(.fractionLength(abs(share) < 0.0995 ? 1 : 0)).locale(locale))
    }

    /// What copies are worth, marked when it is worked out from their condition and so isn't the price as it is.
    static func worth(_ worth: Portfolio.Worth, locale: Locale = .autoupdatingCurrent) -> String {
        let amount = euro(worth.euro, locale: locale)
        return worth.calculated ? "≈\u{a0}" + amount : amount
    }

    /// The same as VoiceOver says it.
    static func spoken(_ worth: Portfolio.Worth, locale: Locale = .autoupdatingCurrent) -> String {
        let amount = euro(worth.euro, locale: locale)
        return worth.calculated ? String(localized: "about \(amount)") : amount
    }

    /// What a part of an entry's worth is made of, such as "55% of €8.47 each". Nil: its amount says it all.
    static func explanation(_ part: Portfolio.WorthPart, locale: Locale = .autoupdatingCurrent) -> String? {
        let price = euro(Double(part.price) / 100, locale: locale)
        guard let share = part.share else { return part.count > 1 ? String(localized: "\(price) each") : nil }
        let percent = (Double(share) / 100).formatted(.percent.locale(locale))
        return part.count > 1 ? String(localized: "\(percent) of \(price) each") : String(localized: "\(percent) of \(price)")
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
