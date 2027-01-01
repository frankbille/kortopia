import Foundation

/// What a card sells for when a company has given it a grade. Only for that very company and grade: a 9 from one company isn't a 9 from another.
public struct GradedPrice: Hashable, Sendable {
    /// Which copies it is for.
    public struct Key: Hashable, Sendable {
        public let cardID, version, company, grade: String

        public init(cardID: String, version: String, company: String, grade: String) {
            (self.cardID, self.version, self.company, self.grade) = (cardID, version, company, grade)
        }
    }

    public let key: Key
    /// Who says so, by the server's name for it, and the currency it comes in. It is never converted before it is shown.
    public let source, currency: String
    /// When the source last gave it. It is renewed every few days, so some days ago isn't old.
    public let day: Day
    /// In hundredths of the currency: what it usually sells for, else the lowest offer.
    public let amount: Int

    public init(key: Key, source: String, currency: String, day: Day, amount: Int) {
        (self.key, self.source, self.currency, self.day, self.amount) = (key, source, currency, day, amount)
    }
}

/// The prices for graded cards that the phone has, one for each card, version, company and grade.
public struct GradedPrices: Equatable, Sendable {
    private let prices: [GradedPrice.Key: GradedPrice]

    /// Of several for the same, the first by the name of the source and then by currency counts, as at the server.
    public init(_ prices: [GradedPrice] = []) {
        self.prices = Dictionary(prices.map { ($0.key, $0) }) { ($0.source, $0.currency) <= ($1.source, $1.currency) ? $0 : $1 }
    }

    /// Never that of another grade, company or version. Nil: there is none.
    public subscript(cardID: String, version: String, grading: Grading) -> GradedPrice? {
        prices[GradedPrice.Key(cardID: cardID, version: version, company: grading.company, grade: grading.grade)]
    }

    public var isEmpty: Bool { prices.isEmpty }
}
