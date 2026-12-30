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

/// What the portfolio was worth when a day ended, with that day's prices. The server works it out.
public struct PortfolioDay: Hashable, Sendable {
    public let day: Day
    /// In whole cents, of the copies that had a price.
    public let value: Int
    /// How much of the change since the day before came from prices. The rest is cards that were added, removed or changed. Nil on the first day.
    public let fromPrices: Int?

    public init(day: Day, value: Int, fromPrices: Int?) { (self.day, self.value, self.fromPrices) = (day, value, fromPrices) }
}
