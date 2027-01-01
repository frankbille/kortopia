import Foundation

/// The scanner's fingerprints of one language's cards.
struct FingerprintFeed: Feed {
    struct Page: FeedPage {
        struct Card: Decodable, Sendable { var card: String, fingerprints: [Data] }

        var cursor: String, more: Bool
        var cards: [Card]
    }

    let store: FingerprintStore
    let language: String
    let data = SyncedData.fingerprints
    let path = "/changes/fingerprints"
    var query: [URLQueryItem] { [URLQueryItem(name: "method", value: store.method), URLQueryItem(name: "language", value: language)] }

    func cursor() async throws -> String? { try await store.cursor(of: language) }
    func startOver() async throws { try await store.startOver(language) }
    func save(_ page: Page) async throws -> Bool { try await store.save(page, of: language) }

    /// The server is older than the app, or no longer keeps what this old app needs. It is asked again next time.
    func missing() -> Bool? {
        store.missing(language)
        return false
    }
}
