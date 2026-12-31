import Foundation

/// A copy of what identifies a card, so a portfolio never depends on the card list. The server has the same.
public struct SavedCard: Codable, Hashable, Sendable {
    /// Language + "/" + source id, e.g. "en/sv01-001".
    public var id: String
    public var name: String
    /// As shown on the card, e.g. "001/198".
    public var number: String
    /// Without the language.
    public var setID: String
    public var setName: String
    /// The most common first.
    public var versions: [String]

    public init(id: String, name: String, number: String, setID: String, setName: String, versions: [String]) {
        self.id = id
        self.name = name
        self.number = number
        self.setID = setID
        self.setName = setName
        self.versions = versions
    }
}

/// One physical copy of a card.
public struct PortfolioCopy: Identifiable, Hashable, Sendable {
    /// In small letters, as the server writes it.
    public let id: String
    public let addedAt: Date
    /// How worn it is, as the server has it. Empty: not set. Can be a code that this version doesn't know.
    public let condition: String
    /// Nil: it isn't graded. A graded copy keeps its condition, which doesn't count meanwhile.
    public let grading: Grading?
    /// Orders copies that were added at the same moment.
    let row: Int64

    public func isNewer(than other: PortfolioCopy) -> Bool { (addedAt, row) > (other.addedAt, other.row) }
}

/// The copies of one version of a card, as the app shows them: a card with a quantity. There is always at least one.
public struct PortfolioEntry: Identifiable, Hashable, Sendable {
    public struct ID: Hashable, Sendable {
        public let cardID: String
        public let version: String

        public init(cardID: String, version: String) { (self.cardID, self.version) = (cardID, version) }
    }

    /// As it was saved with the newest copy.
    public let card: SavedCard
    /// "normal", "reverse", "reverse-pokeball"...; "" when unknown.
    public let version: String
    /// Newest first.
    public let copies: [PortfolioCopy]

    public var id: ID { ID(cardID: card.id, version: version) }
    public var quantity: Int { copies.count }
    /// When the first of them was added.
    public var addedAt: Date { copies.last!.addedAt }

    /// Newest first, by the first copy: a card stays where it is when another copy is added.
    public static func isNewer(_ a: PortfolioEntry, _ b: PortfolioEntry) -> Bool { a.copies.last!.isNewer(than: b.copies.last!) }
}

/// One physical card in the comparison of two sides of a trade.
public struct TradeCard: Identifiable, Hashable, Sendable {
    public enum Side: String, Sendable, CaseIterable {
        case ours, theirs

        public var other: Side { self == .ours ? .theirs : .ours }
    }

    public let id: UUID
    public let card: SavedCard
    public var side: Side
    /// What it counts as. "" as in `PortfolioCopy`: unknown, or not set.
    public var version: String, condition: String
    /// Of the copy that is meant, on our side. The condition doesn't count then.
    public var grading: Grading?
    /// On our side: the copy in the portfolio that is meant. Nil: none fits.
    public var copy: String?
    /// The user has said so. What is only guessed is guessed anew when the card is moved. `conditionChosen` is also that one of the graded copies
    /// was chosen, or one that isn't graded.
    public var versionChosen: Bool, conditionChosen: Bool
    /// Recognised by the number only: there is no picture that confirms it.
    public let numberOnly: Bool
    /// Names the saved scan it came from. Only on this phone, never sent.
    public let stamp: String?
    /// The highest is at the top of its side.
    public var place: Int

    public init(id: UUID = UUID(), card: SavedCard, side: Side, version: String, condition: String = "", grading: Grading? = nil, copy: String? = nil,
                versionChosen: Bool = false, conditionChosen: Bool = false, numberOnly: Bool = false, stamp: String? = nil, place: Int) {
        (self.id, self.card, self.side, self.version, self.condition, self.copy) = (id, card, side, version, condition, copy)
        self.grading = grading
        (self.versionChosen, self.conditionChosen, self.numberOnly, self.place) = (versionChosen, conditionChosen, numberOnly, place)
        self.stamp = stamp
    }
}

/// What one version of a card is worth, in euro.
public struct VersionPrice: Codable, Hashable, Sendable {
    public var version: String
    /// What it usually sells for: Cardmarket's trend.
    public var eur: Double?
    /// The lowest offer.
    public var eurLow: Double?

    /// The trend, else the lowest offer.
    public var value: Double? { eur ?? eurLow }

    /// `value` in whole cents, to add up without fractions that euro in a `Double` have.
    public var cents: Int? { value.map { Int(($0 * 100).rounded()) } }

    public init(version: String, eur: Double? = nil, eurLow: Double? = nil) {
        self.version = version
        self.eur = eur
        self.eurLow = eurLow
    }
}

public struct CardPrices: Hashable, Sendable {
    public var cardID: String
    /// The last day prices were delivered, such as "2026-12-28". Not when one of them last changed.
    public var day: String?
    public var prices: [VersionPrice]

    public init(cardID: String, day: String? = nil, prices: [VersionPrice]) {
        self.cardID = cardID
        self.day = day
        self.prices = prices
    }

    public func price(for version: String) -> VersionPrice? { prices.first { $0.version == version } }

    /// The price of one copy in euro, whatever its condition.
    public func value(for version: String) -> Double? { price(for: version)?.value }
}

/// How much of the usual price a copy is worth in each condition, as the server has it. The rule is the server's too, so that the two agree to the cent.
public struct ConditionShares: Hashable, Sendable {
    /// In whole percent, by the condition's code. A code that isn't here has no share.
    public var percent: [String: Int]

    public init(_ percent: [String: Int] = [:]) { self.percent = percent }

    /// The share of this price that a copy in this condition is worth. Nil: the price as it is. So it is for a graded copy, whatever its condition,
    /// and for a price with only the lowest offer, which is what the cheapest copy costs already.
    public func share(of price: VersionPrice, condition: String, graded: Bool) -> Int? { price.eur == nil || graded ? nil : percent[condition] }

    /// What one copy in this condition is worth, in whole cents, rounded up. Nil: there is no price.
    public func cents(of price: VersionPrice, condition: String, graded: Bool) -> Int? {
        guard let cents = price.cents else { return nil }
        return share(of: price, condition: condition, graded: graded).map { (cents * $0 + 99) / 100 } ?? cents
    }
}
