import Foundation

/// A copy of what identifies a card, so a portfolio never depends on the scanner's card list.
public struct SavedCard: Codable, Hashable, Sendable {
    /// Language + "/" + source id, e.g. "en/sv01-001".
    public var id: String
    public var name: String
    /// As shown on the card, e.g. "001/198".
    public var number: String
    public var setID: String
    public var setName: String
    /// Base URL of the image.
    public var image: String?
    public var versions: [String]

    public init(id: String, name: String, number: String, setID: String, setName: String,
                image: String?, versions: [String]) {
        self.id = id
        self.name = name
        self.number = number
        self.setID = setID
        self.setName = setName
        self.image = image
        self.versions = versions
    }
}

public struct PortfolioEntry: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var card: SavedCard
    /// "normal", "reverse", "reverse-pokeball"...; "" when unknown.
    public var version: String
    public var quantity: Int
    public var addedAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), card: SavedCard, version: String, quantity: Int,
                addedAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.card = card
        self.version = version
        self.quantity = quantity
        self.addedAt = addedAt
        self.updatedAt = updatedAt
    }
}

public struct VersionPrice: Codable, Hashable, Sendable {
    public var version: String
    /// Cardmarket trend.
    public var eur: Double?
    public var eurLow: Double?
    /// TCGplayer market.
    public var usd: Double?

    /// Cardmarket and TCGplayer are so far apart that one of them must be wrong, and either can be.
    /// Not for cards of little value, where it doesn't matter.
    public var isUncertain: Bool {
        guard let eur = eur ?? eurLow, let usd else { return false }
        return max(eur, usd) >= 5 && max(eur, usd) > 5 * min(eur, usd)
    }

    public init(version: String, eur: Double? = nil, eurLow: Double? = nil, usd: Double? = nil) {
        self.version = version
        self.eur = eur
        self.eurLow = eurLow
        self.usd = usd
    }
}

public struct CardPrices: Codable, Hashable, Sendable {
    public var cardID: String
    public var fetchedAt: Date
    public var prices: [VersionPrice]

    public init(cardID: String, fetchedAt: Date, prices: [VersionPrice]) {
        self.cardID = cardID
        self.fetchedAt = fetchedAt
        self.prices = prices
    }

    /// EUR value of one copy: the trend, else the lowest price. USD is never mixed in.
    public func value(for version: String) -> Double? {
        let price = prices.first { $0.version == version }
        return price?.eur ?? price?.eurLow
    }

    /// USD value of one copy, to be shown and summed separately from EUR.
    public func usdValue(for version: String) -> Double? {
        prices.first { $0.version == version }?.usd
    }
}
