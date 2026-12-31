import Foundation

/// Milliseconds since 1970, as the server counts.
extension Date {
    var milliseconds: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
    init(milliseconds: Int64) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
}

/// What a copy is graded with from now on, all of it. As the server gets it, an empty company and nothing else takes the grading away.
struct GradingChange: Codable, Equatable, Sendable {
    let grading: Grading?

    init(_ grading: Grading?) { self.grading = grading }

    private enum Key: String, CodingKey { case company }

    init(from decoder: any Decoder) throws {
        let company = try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .company)
        grading = company.isEmpty ? nil : try Grading(from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        if let grading { return try grading.encode(to: encoder) }
        var container = encoder.container(keyedBy: Key.self)
        try container.encode("", forKey: .company)
    }
}

/// Something done to one copy, as it waits in the queue and as the server gets it.
struct PortfolioChange: Encodable, Equatable, Sendable {
    /// "restore" undoes a removal, as if the copy had been there all the time. It needs only the copy.
    enum Kind: String, Encodable { case add, change, remove, restore }

    /// The server does nothing when it gets the same one again.
    var id: String
    var type: Kind
    var copy: String
    var card: SavedCard?
    var version: String?
    var condition: String?
    /// Only in a change of its own, never in an "add": one that is refused would take the card with it. Nil: nothing is said about it.
    var grading: GradingChange?
    var at: Int64
}

struct PortfolioRequest: Encodable, Sendable {
    var cursor: String?
    var limit: Int
    var changes: [PortfolioChange]
}

struct PortfolioAnswer: Decodable, Sendable {
    struct Copy: Decodable, Sendable {
        var id: String
        var card: SavedCard
        var version: String
        var condition: String
        var grading: Grading?
        var addedAt: Int64
    }

    struct Refused: Decodable, Sendable { var id: String, code: String }

    var cursor: String
    var more: Bool
    var refused: [Refused]
    var copies: [Copy]
    var removed: [String]
    /// In every answer. Without it, the server is from before there were any.
    var conditionShares: [String: Int]?
    /// The same. Without it, the server takes no gradings.
    var gradingCompanies: [GradingCompany]?
}
