import Foundation

/// The rates of one day, as the server has them. Prices stay in euro; these are only for showing them in another currency.
public struct ExchangeRates: Equatable, Sendable {
    public let day: Day
    /// What one of the server's base currency is worth, by currency code. Always with EUR.
    public let rates: [String: Double]

    /// For tests and samples: in euro, unless there is another rate for it.
    public init(day: Day, rates: [String: Double]) {
        (self.day, self.rates) = (day, rates.merging(["EUR": 1]) { given, _ in given })
    }

    /// What one euro is worth. Nil without a rate for it.
    public func perEuro(_ code: String) -> Double? {
        if code == "EUR" { return 1 }
        guard let rate = rates[code], let euro = rates["EUR"] else { return nil }
        return rate / euro
    }
}

/// The server's answer, which is also how they are saved.
extension ExchangeRates: Codable {
    private enum Key: String, CodingKey { case day, base, rates }

    public init(from decoder: any Decoder) throws {
        let answer = try decoder.container(keyedBy: Key.self)
        guard let day = Day(try answer.decode(String.self, forKey: .day)) else {
            throw DecodingError.dataCorruptedError(forKey: .day, in: answer, debugDescription: "Not a day")
        }
        var rates = try answer.decode([String: Double].self, forKey: .rates).filter { $0.value.isFinite && $0.value > 0 }
        if let base = try answer.decodeIfPresent(String.self, forKey: .base) { rates[base] = 1 }
        // Without the euro's own rate, the others say nothing about the prices.
        guard rates["EUR"] != nil else { throw DecodingError.dataCorruptedError(forKey: .rates, in: answer, debugDescription: "No euro") }
        (self.day, self.rates) = (day, rates)
    }

    public func encode(to encoder: any Encoder) throws {
        var answer = encoder.container(keyedBy: Key.self)
        try answer.encode(day.text, forKey: .day)
        try answer.encode(rates, forKey: .rates)
    }
}

/// What one euro was worth on each day, in the currencies that something was added up in.
public struct RateHistory: Equatable, Sendable {
    /// By currency, the oldest first.
    private var days: [String: [Entry]]

    private struct Entry: Equatable, Sendable {
        let day: Day, perEuro: Double
    }

    /// - Parameter rates: in any order.
    public init(_ rates: [(day: Day, currency: String, perEuro: Double)] = []) {
        days = Dictionary(grouping: rates, by: \.currency).mapValues { $0.map { Entry(day: $0.day, perEuro: $0.perEuro) }.sorted { $0.day < $1.day } }
    }

    /// With the newest rates too, which can have come before their day is in the history.
    public func with(_ newest: ExchangeRates?) -> RateHistory {
        guard let newest else { return self }
        var all = self
        for currency in newest.rates.keys {
            guard let perEuro = newest.perEuro(currency) else { continue }
            let entry = Entry(day: newest.day, perEuro: perEuro)
            if let last = all.days[currency]?.last, last.day > entry.day { continue }
            if all.days[currency]?.last?.day == entry.day { all.days[currency]!.removeLast() }
            all.days[currency, default: []].append(entry)
        }
        return all
    }

    /// Of that day, or else of the last day before it: there are none for weekends and some holidays. Nil before the first day there is.
    public func perEuro(_ currency: String, on day: Day) -> Double? {
        if currency == "EUR" { return 1 }
        guard let days = days[currency] else { return nil }
        var low = 0, high = days.count
        while low < high {
            let middle = (low + high) / 2
            if days[middle].day <= day { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? days[low - 1].perEuro : nil
    }
}
