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
