import Foundation
import GRDB

/// What the portfolio was worth each day. Kept with the portfolio, as it is one user's, but with a position of its own.
struct ValueFeed: Feed {
    struct Page: FeedPage {
        struct Value: Decodable, Sendable { var day: String, source: String, currency: String, value: Int, fromPrices: Int? }

        var cursor: String, more: Bool
        var days: [Value]
    }

    let portfolio: PortfolioDatabase
    let data = SyncedData.values
    let path = "/portfolio/values"
    /// Few enough that saving them never keeps somebody waiting who changes the portfolio meanwhile.
    let query = [URLQueryItem(name: "limit", value: "500")]

    func cursor() async throws -> String? { try await portfolio.db.read { try FeedPosition.read($0, data.name).cursor } }
    func startOver() async throws { try await portfolio.db.write { try FeedPosition.startOver($0, data.name) } }

    func save(_ page: Page) async throws -> Bool {
        let name = data.name
        return try await portfolio.db.write { db in
            let position = try FeedPosition.read(db, name)
            var changed = false
            for value in page.days {
                // A day that can't be read is left out, not the rest with it.
                guard let day = Day(value.day)?.number else { continue }
                // Only when it is another one, to tell whether there is anything to show.
                try db.cachedStatement(sql: """
                    INSERT INTO portfolioDay (source, currency, day, value, fromPrices, round) VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT DO UPDATE SET value = excluded.value, fromPrices = excluded.fromPrices
                    WHERE value <> excluded.value OR fromPrices IS NOT excluded.fromPrices
                    """).execute(arguments: [value.source, value.currency, day, value.value, value.fromPrices, position.round])
                if db.changesCount > 0 { changed = true }
                // That it came in this round is nothing to tell about.
                try db.cachedStatement(sql: "UPDATE portfolioDay SET round = ? WHERE source = ? AND currency = ? AND day = ?")
                    .execute(arguments: [position.round, value.source, value.currency, day])
            }
            try FeedPosition.advance(db, name, cursor: page.cursor, more: page.more) { round in
                try db.execute(sql: "DELETE FROM portfolioDay WHERE round <> ?", arguments: [round])
                if db.changesCount > 0 || !position.complete { changed = true }
            }
            return changed
        }
    }
}
