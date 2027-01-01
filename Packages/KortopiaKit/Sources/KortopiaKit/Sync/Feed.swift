import Foundation

/// What a sync can change on the phone.
public enum SyncedData: Sendable, CaseIterable { case portfolio, prices, cards, fingerprints, values, rates, gradedPrices }

/// An answer with a part of what is new.
protocol FeedPage: Decodable, Sendable {
    var cursor: String { get }
    var more: Bool { get }
}

/// One kind of data that is only fetched. To add another: a page, a feed that saves it, a case in `SyncedData`, and a place in
/// `SyncEngine.feeds`. The engine does the rest: pages, being cut off, and starting over.
protocol Feed: Sendable {
    associatedtype Page: FeedPage
    var data: SyncedData { get }
    /// After `/api/v1`.
    var path: String { get }
    var query: [URLQueryItem] { get }

    /// Nil: from the start.
    func cursor() async throws -> String?
    /// Saves the page and its cursor in one transaction. Whether anything became different.
    func save(_ page: Page) async throws -> Bool
    /// The server doesn't know the cursor any more. What is there stays until all has come again.
    func startOver() async throws
    /// The server says that it has no such data. Nil: that is a fault. Else it is all right, and whether anything became different on the phone.
    func missing() async throws -> Bool?
}

extension Feed {
    func missing() async throws -> Bool? { nil }
}
