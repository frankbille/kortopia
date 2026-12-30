/// The languages of the cards.
public enum CardLanguage {
    /// In order of importance. English always comes first, so that English cards can be scanned as soon as possible.
    public static let all = ["en", "ja", "zh-tw", "zh-cn"]

    /// Prices and cards are fetched in two lots, each with its own cursor: a cursor is only good for the same languages.
    static let first = ["en"]
    static let others = all.filter { !first.contains($0) }

    /// The name under which it is saved how far the lot with this language has come.
    static func position(_ data: String, of language: String) -> String { first.contains(language) ? data : "\(data)-other" }

    /// The ids of this language, as a range that an index can be used for: "0" comes right after "/".
    static func ids(of language: String) -> (from: String, below: String) { ("\(language)/", "\(language)0") }
}
