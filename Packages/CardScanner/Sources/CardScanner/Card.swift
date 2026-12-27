import Foundation

/// One card in one language.
public struct Card: Codable, Hashable, Identifiable, Sendable {
    /// Language + "/" + the source's card id, e.g. "en/sv01-001". Never changes: saved portfolios point to it.
    public let id: String
    public let name: String
    public let number: String
    public let setID: String
    public let setName: String
    /// Printed set size, or 0 for promos and energies, which don't print one.
    public let official: Int
    /// Reference images. Empty: only recognisable by its printed number.
    public let refs: [String]
    /// "12/198", "TG1/TG30", "SL1" or "SVP 45", as the text reader reports it. Nil if unknown.
    public let printed: String?
    /// E.g. ["normal", "reverse", "reverse-pokeball"], most common first. May be empty.
    public let versions: [String]
    /// Image base URL; append "/low.webp" or "/high.webp".
    public let image: String?

    /// Another card, maybe one without a picture, prints this one again, so the artwork alone doesn't say that it is this one.
    public let reprinted: Bool
    /// The card carries the anniversary stamp, which tells it from the card it reprints.
    public let stamped: Bool
    /// Who drew it, if known. Cards by different people don't have the same artwork.
    public let illustrator: String?
    /// The number is printed bottom right, as before 2017, not bottom left. Says which corner to read first.
    public let numberOnRight: Bool

    public var language: String { String(id.prefix { $0 != "/" }) }
    public var displayNumber: String {
        official > 0 && number.first?.isNumber == true ? "\(number)/\(String(format: "%03d", official))" : "#\(number)"
    }

    public init(id: String, name: String, number: String, setID: String, setName: String, official: Int,
                refs: [String], printed: String?, versions: [String] = [], image: String? = nil,
                reprinted: Bool = false, stamped: Bool = false, illustrator: String? = nil, numberOnRight: Bool = false) {
        self.id = id
        self.name = name
        self.number = number
        self.setID = setID
        self.setName = setName
        self.official = official
        self.refs = refs
        self.printed = printed
        self.versions = versions
        self.image = image
        self.reprinted = reprinted
        self.stamped = stamped
        self.illustrator = illustrator
        self.numberOnRight = numberOnRight
    }
}

/// A card and how much its artwork resembles the frame (cosine similarity).
public struct Candidate: Sendable, Equatable {
    public let card: Card
    public let similarity: Float

    public init(card: Card, similarity: Float) {
        self.card = card
        self.similarity = similarity
    }
}
