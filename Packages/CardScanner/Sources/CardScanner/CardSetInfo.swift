/// What the card data says about one set in one language.
public struct CardSetInfo: Identifiable, Sendable {
    public let language: String
    public let setID: String
    public let name: String
    /// Such as "2023-03-31".
    public let releaseDate: String
    /// Printed set size, or 0 if the set doesn't print one.
    public let official: Int
    public let cards: ArraySlice<Card>

    /// Two languages can have the same set id.
    public var id: String { "\(language)/\(setID)" }

    public init(language: String, setID: String, name: String, releaseDate: String, official: Int, cards: ArraySlice<Card>) {
        self.language = language
        self.setID = setID
        self.name = name
        self.releaseDate = releaseDate
        self.official = official
        self.cards = cards
    }
}
