import Foundation
import GRDB

/// The languages the app has a scanner for.
private let languages = [URLQueryItem(name: "language", value: "en")]

/// Sets and cards.
struct CardFeed: Feed {
    struct Page: FeedPage {
        struct CardSet: Decodable, Sendable { var id: String, name: String, releaseDate: String?, official: Int? }
        struct Images: Decodable, Sendable { var small: String?, large: String? }
        struct Card: Decodable, Sendable { var id: String, set: String, name: String, number: String, versions: [String], images: Images }

        var cursor: String, more: Bool
        var sets: [CardSet], cards: [Card]
        var removedSets: [String], removedCards: [String]
    }

    let catalog: Catalog
    let data = SyncedData.cards
    let path = "/changes/cards"
    let query = languages + [URLQueryItem(name: "limit", value: "1000")]

    func cursor() async throws -> String? { try await catalog.cursor(data) }
    func startOver() async throws { try await catalog.startOver(data) }

    func save(_ page: Page) async throws -> Bool {
        // Made before the transaction, to keep that short.
        let versions = try page.cards.map { String(decoding: try JSONEncoder().encode($0.versions), as: UTF8.self) }
        return try await catalog.save(data, page) { db, round in
            for set in page.sets {
                try db.cachedStatement(sql: "INSERT OR REPLACE INTO cardSet (id, name, releaseDate, official, round) VALUES (?, ?, ?, ?, ?)")
                    .execute(arguments: [set.id, set.name, set.releaseDate, set.official ?? 0, round])
            }
            for (card, versions) in zip(page.cards, versions) {
                try db.cachedStatement(sql: "INSERT OR REPLACE INTO card (id, setID, name, number, versions, small, large, round) VALUES (?, ?, ?, ?, ?, ?, ?, ?)")
                    .execute(arguments: [card.id, card.set, card.name, card.number, versions, card.images.small, card.images.large, round])
            }
            for id in page.removedSets { try db.execute(sql: "DELETE FROM cardSet WHERE id = ?", arguments: [id]) }
            for id in page.removedCards { try db.execute(sql: "DELETE FROM card WHERE id = ?", arguments: [id]) }
        } whenAllCame: { db, round in
            try db.execute(sql: "DELETE FROM cardSet WHERE round <> ?", arguments: [round])
            try db.execute(sql: "DELETE FROM card WHERE round <> ?", arguments: [round])
        }
    }
}

struct PriceFeed: Feed {
    struct Page: FeedPage {
        struct Source: Decodable, Sendable { var source: String, currency: String, day: String }
        struct Price: Decodable, Sendable { var card: String, version: String, source: String, currency: String, market: Int?, low: Int? }

        var cursor: String, more: Bool
        var sources: [Source], prices: [Price]
    }

    let catalog: Catalog
    let data = SyncedData.prices
    let path = "/changes/prices"
    let query = languages + [URLQueryItem(name: "limit", value: "2000")]

    func cursor() async throws -> String? { try await catalog.cursor(data) }
    func startOver() async throws { try await catalog.startOver(data) }

    func save(_ page: Page) async throws -> Bool {
        try await catalog.save(data, page) { db, round in
            for source in page.sources {
                // Only when it is another one: this comes with every answer.
                try db.execute(sql: """
                    INSERT INTO priceDay (source, currency, day) VALUES (?, ?, ?)
                    ON CONFLICT DO UPDATE SET day = excluded.day WHERE day <> excluded.day
                    """, arguments: [source.source, source.currency, source.day])
            }
            for price in page.prices {
                if price.market == nil, price.low == nil { // there no longer is one
                    try db.cachedStatement(sql: "DELETE FROM price WHERE cardID = ? AND version = ? AND source = ? AND currency = ?")
                        .execute(arguments: [price.card, price.version, price.source, price.currency])
                } else {
                    try db.cachedStatement(sql: "INSERT OR REPLACE INTO price (cardID, version, source, currency, market, low, round) VALUES (?, ?, ?, ?, ?, ?, ?)")
                        .execute(arguments: [price.card, price.version, price.source, price.currency, price.market, price.low, round])
                }
            }
        } whenAllCame: { db, round in
            try db.execute(sql: "DELETE FROM price WHERE round <> ?", arguments: [round])
        }
    }
}

private extension Catalog {
    func cursor(_ data: SyncedData) async throws -> String? { try await db.read { try FeedPosition.read($0, data.name).cursor } }
    func startOver(_ data: SyncedData) async throws { try await db.write { try FeedPosition.startOver($0, data.name) } }

    func save(_ data: SyncedData, _ page: some FeedPage, rows: @escaping @Sendable (Database, _ round: Int) throws -> Void,
              whenAllCame: @escaping @Sendable (Database, _ round: Int) throws -> Void) async throws -> Bool {
        let (cursor, more) = (page.cursor, page.more)
        return try await db.write { db in
            let before = db.totalChangesCount
            try rows(db, FeedPosition.read(db, data.name).round)
            var changed = db.totalChangesCount > before
            try FeedPosition.advance(db, data.name, cursor: cursor, more: more) { round in
                try whenAllCame(db, round)
                changed = true
            }
            return changed
        }
    }
}
