import Foundation
import GRDB

private func query(_ languages: [String], limit: String) -> [URLQueryItem] {
    languages.map { URLQueryItem(name: "language", value: $0) } + [URLQueryItem(name: "limit", value: limit)]
}

/// Sets and cards.
struct CardFeed: Feed {
    struct Page: FeedPage {
        struct CardSet: Decodable, Sendable {
            var id: String, name: String, releaseDate: String?, official: Int?
            var series: String? = nil, names: [String: String]? = nil
        }
        struct Images: Decodable, Sendable { var small: String?, large: String? }
        struct Card: Decodable, Sendable {
            var id: String, set: String, name: String, number: String, versions: [String], images: Images
            var printed: String?, illustrator: String?, reprinted: Bool?, stamped: Bool?
            var names: [String: String]? = nil
        }

        var cursor: String, more: Bool
        var sets: [CardSet], cards: [Card]
        var removedSets: [String], removedCards: [String]
    }

    let catalog: Catalog
    let languages: [String]
    let data = SyncedData.cards
    let path = "/changes/cards"
    var query: [URLQueryItem] { KortopiaKit.query(languages, limit: "1000") }
    private var position: String { CardLanguage.position("cards", of: languages[0]) }

    func cursor() async throws -> String? { try await catalog.cursor(position) }
    func startOver() async throws { try await catalog.startOver(position) }

    func save(_ page: Page) async throws -> Bool {
        // Made before the transaction, to keep that short.
        let versions = try page.cards.map { String(decoding: try JSONEncoder().encode($0.versions), as: UTF8.self) }
        return try await catalog.save(position, page) { db, round in
            for set in page.sets {
                try db.cachedStatement(sql: """
                    INSERT OR REPLACE INTO cardSet (id, name, releaseDate, official, series, names, round) VALUES (?, ?, ?, ?, ?, ?, ?)
                    """).execute(arguments: [set.id, set.name, set.releaseDate, set.official ?? 0, set.series,
                                              Catalog.savedNames(set.names ?? [:]), round])
            }
            for (card, versions) in zip(page.cards, versions) {
                try db.cachedStatement(sql: """
                    INSERT OR REPLACE INTO card (id, setID, name, number, versions, small, large, round, printed, illustrator, reprinted, stamped, names)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """).execute(arguments: [card.id, card.set, card.name, card.number, versions, card.images.small, card.images.large, round,
                                             card.printed, card.illustrator, card.reprinted ?? false, card.stamped ?? false,
                                             Catalog.savedNames(card.names ?? [:])])
            }
            for id in page.removedSets { try db.execute(sql: "DELETE FROM cardSet WHERE id = ?", arguments: [id]) }
            for id in page.removedCards { try db.execute(sql: "DELETE FROM card WHERE id = ?", arguments: [id]) }
        } whenAllCame: { [languages] db, round in
            // Only of these languages: the others have rounds of their own.
            for language in languages {
                let ids = CardLanguage.ids(of: language)
                try db.execute(sql: "DELETE FROM cardSet WHERE id >= ? AND id < ? AND round <> ?", arguments: [ids.from, ids.below, round])
                try db.execute(sql: "DELETE FROM card WHERE id >= ? AND id < ? AND round <> ?", arguments: [ids.from, ids.below, round])
            }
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
    let languages: [String]
    let data = SyncedData.prices
    let path = "/changes/prices"
    var query: [URLQueryItem] { KortopiaKit.query(languages, limit: "2000") }
    private var position: String { CardLanguage.position("prices", of: languages[0]) }

    func cursor() async throws -> String? { try await catalog.cursor(position) }
    func startOver() async throws { try await catalog.startOver(position) }

    func save(_ page: Page) async throws -> Bool {
        try await catalog.save(position, page) { db, round in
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
        } whenAllCame: { [languages] db, round in
            for language in languages {
                let ids = CardLanguage.ids(of: language)
                try db.execute(sql: "DELETE FROM price WHERE cardID >= ? AND cardID < ? AND round <> ?", arguments: [ids.from, ids.below, round])
            }
        }
    }
}

private extension Catalog {
    func cursor(_ name: String) async throws -> String? { try await db.read { try FeedPosition.read($0, name).cursor } }
    func startOver(_ name: String) async throws { try await db.write { try FeedPosition.startOver($0, name) } }

    func save(_ name: String, _ page: some FeedPage, rows: @escaping @Sendable (Database, _ round: Int) throws -> Void,
              whenAllCame: @escaping @Sendable (Database, _ round: Int) throws -> Void) async throws -> Bool {
        let (cursor, more) = (page.cursor, page.more)
        let changed = try await db.write { db in
            let before = db.totalChangesCount
            try rows(db, FeedPosition.read(db, name).round)
            var changed = db.totalChangesCount > before
            try FeedPosition.advance(db, name, cursor: cursor, more: more) { round in
                try whenAllCame(db, round)
                changed = true
            }
            return changed
        }
        // The search follows the cards and sets, not the prices.
        if changed && name.hasPrefix("cards") { noteChange() }
        return changed
    }
}
