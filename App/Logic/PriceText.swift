import Foundation
import KortopiaKit

/// The currency that prices in euro are shown in. They are stored, added up and compared in euro; only the text changes.
struct ShownCurrency: Equatable {
    let code: String
    let perEuro: Double

    static let euro = ShownCurrency(code: "EUR", perEuro: 1)
}

/// Turns amounts into text in one currency. Nothing has a currency by itself, so that no price is left in another than the rest.
struct PriceText: Equatable {
    let currency: ShownCurrency
    var locale = Locale.autoupdatingCurrent

    /// In the currency it is shown in. Nil without a price.
    func amount(_ price: VersionPrice?) -> String? {
        price?.value.map { euro($0) }
    }

    /// - Parameter prices: nil when they haven't come yet.
    func text(_ prices: CardPrices?, version: String) -> String {
        guard let prices else { return Self.unknown }
        return amount(prices.prices.first { $0.version == version }) ?? Self.none
    }

    /// An amount in euro, in the currency it is shown in.
    func euro(_ value: Double) -> String { inShownCurrency(value * currency.perEuro) }

    /// An amount that is in the currency it is shown in already.
    func inShownCurrency(_ amount: Double) -> String {
        amount.formatted(.currency(code: currency.code).locale(locale))
    }

    /// For the amounts beside a graph.
    var whole: FloatingPointFormatStyle<Double>.Currency {
        .currency(code: currency.code).precision(.fractionLength(0...2)).locale(locale)
    }

    /// Cents in euro as an amount in the currency it is shown in, to draw with.
    func shown(_ cents: Int) -> Double { shown(exactly: Double(cents)) }

    private func shown(exactly cents: Double) -> Double { cents / 100 * currency.perEuro }

    /// What is between two sums in cents, as they are shown: each is rounded to the currency's decimals first, so that the numbers on the
    /// screen add up.
    func difference(_ a: Double, _ b: Double) -> Double {
        let english = Locale(identifier: "en_US_POSIX")
        // As many as the currency is written with: a yen has none.
        let digits = 0.0.formatted(.currency(code: currency.code).locale(english)).split(separator: ".").dropFirst().first?.count(where: \.isNumber) ?? 0
        // Rounded as the text is.
        let style = FloatingPointFormatStyle<Double>(locale: english).precision(.fractionLength(digits)).grouping(.never)
        func rounded(_ cents: Double) -> Double { Double(shown(exactly: cents).formatted(style)) ?? shown(exactly: cents) }
        return rounded(a) - rounded(b)
    }

    /// How much a value has changed, in cents: "+€312" or "-€0.45". Large amounts are whole.
    func change(_ cents: Int) -> String {
        let amount = shown(cents)
        let style = FloatingPointFormatStyle<Double>.Currency(code: currency.code, locale: locale).sign(strategy: .always(showZero: false))
        // Below a hundred, as many decimals as the currency has: a yen has none.
        return amount.formatted(abs(amount) < 100 ? style : style.precision(.fractionLength(0)))
    }

    /// The same as VoiceOver says it, as it may pass over a sign.
    func spokenChange(_ cents: Int) -> String {
        let amount = change(abs(cents)).replacing("+", with: "")
        return cents == 0 ? amount : cents > 0 ? String(localized: "plus \(amount)") : String(localized: "minus \(amount)")
    }

    /// The part of the value that prices were behind, without a sign: the amount beside it has one. Nil when it is too small to be anything but 0.
    static func percent(_ share: Double?, locale: Locale = .autoupdatingCurrent) -> String? {
        guard let share, abs(share) > 0.0005 else { return nil }
        return abs(share).formatted(.percent.precision(.fractionLength(abs(share) < 0.0995 ? 1 : 0)).locale(locale))
    }

    /// What copies are worth, marked when it is worked out from their condition and so isn't the price as it is.
    func worth(_ worth: Portfolio.Worth) -> String {
        let amount = euro(worth.euro)
        return worth.calculated ? "≈\u{a0}" + amount : amount
    }

    /// The same as VoiceOver says it.
    func spoken(_ worth: Portfolio.Worth) -> String {
        let amount = euro(worth.euro)
        return worth.calculated ? String(localized: "about \(amount)") : amount
    }

    /// What a part of an entry's worth is made of, such as "55% of €8.47 each". Nil: its amount says it all.
    func explanation(_ part: Portfolio.WorthPart) -> String? {
        let price = euro(part.copy.price / 100), several = part.count > 1
        switch part.copy.basis {
        case .usual:
            return several ? String(localized: "\(price) each") : nil
        case .condition(let share):
            let percent = (Double(share) / 100).formatted(.percent.locale(locale))
            return several ? String(localized: "\(percent) of \(price) each") : String(localized: "\(percent) of \(price)")
        case .grade(_, let day):
            // On one line, whatever comes before it.
            let day = Self.day(day.date).replacing(" ", with: "\u{a0}")
            return several ? String(localized: "\(price) each · price for this grade from \(day)") : String(localized: "Price for this grade from \(day)")
        case .asUngraded:
            return several ? String(localized: "\(price) each · price of a card that isn't graded") : String(localized: "Price of a card that isn't graded")
        }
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
