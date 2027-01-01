import Foundation

/// A day as the server counts them: from midnight to midnight in Central Europe, wherever the phone is. That is how the prices are dated.
public struct Day: Hashable, Comparable, Sendable {
    /// Days since 1 January 1970.
    public let number: Int

    /// The server's rule too, and never a setting: days that are there already would be wrong in another zone.
    private static let zone = TimeZone(identifier: "Europe/Berlin")!
    private static let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    public init(number: Int) { self.number = number }

    /// The day it is, or was, at that moment.
    public init(_ moment: Date) {
        number = Int(((moment.timeIntervalSince1970 + Double(Self.zone.secondsFromGMT(for: moment))) / 86_400).rounded(.down))
    }

    /// Such as "2030-06-15". Nil for anything else.
    public init?(_ text: String) {
        guard let date = try? Date(text, strategy: .iso8601.year().month().day()) else { return nil }
        number = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        // The parser makes 30 February into 2 March, and leaves what comes after a date.
        if self.text != text { return nil }
    }

    /// Such as "2030-06-15".
    public var text: String { date.formatted(.iso8601.year().month().day()) }

    /// Its midnight in UTC, for calendars and texts that count in UTC.
    public var date: Date { Date(timeIntervalSince1970: Double(number) * 86_400) }

    /// The same day so many weeks, months or years earlier: the last one of the month when that one is shorter.
    public func before(_ component: Calendar.Component, _ count: Int = 1) -> Day {
        let date = Self.calendar.date(byAdding: component, value: -count, to: date)!
        return Day(number: Int((date.timeIntervalSince1970 / 86_400).rounded(.down)))
    }

    public static func < (a: Day, b: Day) -> Bool { a.number < b.number }
}

/// What the portfolio was worth when a day ended, with that day's prices. The server works it out, and converts nothing.
public struct PortfolioDay: Hashable, Sendable {
    /// What the copies with a price for their company and grade were worth, in the currency of those prices. They are in no other number of the day.
    public struct Graded: Codable, Hashable, Sendable {
        public let source, currency: String
        /// In hundredths of the currency.
        public let value: Int
        /// As `fromPrices` of the day, and the rest of the change. Nil on the first day.
        public let fromPrices, fromCards: Int?

        public init(source: String, currency: String, value: Int, fromPrices: Int?, fromCards: Int?) {
            (self.source, self.currency, self.value, self.fromPrices, self.fromCards) = (source, currency, value, fromPrices, fromCards)
        }
    }

    public let day: Day
    /// In whole cents, of the copies that had a price.
    public let value: Int
    /// How much of the change since the day before came from prices. The rest is cards that were added, removed or changed. Nil on the first day.
    public let fromPrices: Int?
    /// Empty when `value` is all there is.
    public let graded: [Graded]

    public init(day: Day, value: Int, fromPrices: Int?, graded: [Graded] = []) {
        (self.day, self.value, self.fromPrices, self.graded) = (day, value, fromPrices, graded)
    }
}

extension PortfolioDay {
    /// The days with everything in `value` and `fromPrices`, in euro. Each amount is converted with the rate of its own day.
    ///
    /// A card with a price in another currency is also worth more or less when only the rate moves. Nobody added or removed a card then, so that
    /// counts as prices. A day without a rate is left out, as no rate is ever made up: the line goes on to the next day.
    public static func inEuro(_ days: [PortfolioDay], _ rates: RateHistory) -> [PortfolioDay] {
        guard days.contains(where: { !$0.graded.isEmpty }) else { return days }
        var euro: [PortfolioDay] = [], before: Day?
        euro.reserveCapacity(days.count)
        for day in days {
            defer { before = day.day }
            guard let value = day.graded.sum({ part in rates.perEuro(part.currency, on: day.day).map { Double(part.value) / $0 } }) else { continue }
            // All of them have a rate by now.
            let prices = day.graded.sum { part in
                let rate = rates.perEuro(part.currency, on: day.day)!, rateBefore = before.flatMap { rates.perEuro(part.currency, on: $0) } ?? rate
                let cards = part.fromCards ?? part.value, valueBefore = part.value - (part.fromPrices ?? 0) - cards
                return Double(part.value - cards) / rate - Double(valueBefore) / rateBefore
            }!
            euro.append(PortfolioDay(day: day.day, value: day.value + Int(value.rounded()), fromPrices: day.fromPrices.map { $0 + Int(prices.rounded()) }))
        }
        return euro
    }

    /// What the rates have done since this day to what it says, in cents: for the value now, which has the newest rates.
    public func movedByRates(_ rates: RateHistory, until now: Day) -> Int {
        Int((graded.sum { part in
            guard let then = rates.perEuro(part.currency, on: day), let now = rates.perEuro(part.currency, on: now) else { return nil }
            return Double(part.value) / now - Double(part.value) / then
        } ?? 0).rounded())
    }
}

private extension [PortfolioDay.Graded] {
    /// Nil if one of them is.
    func sum(_ amount: (PortfolioDay.Graded) -> Double?) -> Double? {
        var sum = 0.0
        for part in self {
            guard let amount = amount(part) else { return nil }
            sum += amount
        }
        return sum
    }
}
