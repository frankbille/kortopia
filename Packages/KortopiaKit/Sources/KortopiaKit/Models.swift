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
    /// Orders copies that were added at the same moment.
    let row: Int64

    func isNewer(than other: PortfolioCopy) -> Bool { (addedAt, row) > (other.addedAt, other.row) }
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

/// What one version of a card is worth, in euro.
public struct VersionPrice: Codable, Hashable, Sendable {
    public var version: String
    /// What it usually sells for: Cardmarket's trend.
    public var eur: Double?
    /// The lowest offer.
    public var eurLow: Double?

    /// The trend, else the lowest offer.
    public var value: Double? { eur ?? eurLow }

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

    /// The value of one copy in euro.
    public func value(for version: String) -> Double? { prices.first { $0.version == version }?.value }
}
