import Foundation
import GRDB

/// What the portfolio was worth each day. Kept with the portfolio, as it is one user's, but with a position of its own.
struct ValueFeed: Feed {
    struct Page: FeedPage {
        struct Value: Decodable, Sendable {
            var day: String, source: String, currency: String, value: Int, fromPrices: Int?
            /// Left out by a server from before there were prices for graded cards, which counts them with the ordinary one.
            var graded: [PortfolioDay.Graded]?
        }

        var cursor: String, more: Bool
        var days: [Value]
    }

    let portfolio: PortfolioDatabase
    /// Whether graded copies count with the price for their grade. Those are in another currency, so without exchange rates they can't be added up,
    /// neither here nor in the value now. A cursor is only good for the same answer: after another one, all days come once more.
    var graded = true
    let data = SyncedData.values
    let path = "/portfolio/values"
    /// Few enough that saving them never keeps somebody waiting who changes the portfolio meanwhile.
    var query: [URLQueryItem] { [URLQueryItem(name: "limit", value: "500")] + (graded ? [URLQueryItem(name: "graded", value: "true")] : []) }

    func cursor() async throws -> String? { try await portfolio.db.read { try FeedPosition.read($0, data.name).cursor } }

    func startOver() async throws {
        try await portfolio.db.write { db in
            let position = try FeedPosition.read(db, data.name)
            // What had come of a round that was never finished. Those that are shown are from the round before it.
            if position.fetchingAll { try db.execute(sql: "DELETE FROM portfolioDay WHERE round = ?", arguments: [position.round]) }
            try FeedPosition.startOver(db, data.name)
        }
    }

    /// While all days come once more they are kept beside the ones from before, and take their place together: in between, one part of the graph
    /// could have been worked out in another way than the rest.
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
                    INSERT INTO portfolioDay (round, source, currency, day, value, fromPrices, graded) VALUES (?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT DO UPDATE SET value = excluded.value, fromPrices = excluded.fromPrices, graded = excluded.graded
                    WHERE value <> excluded.value OR fromPrices IS NOT excluded.fromPrices OR graded IS NOT excluded.graded
                    """).execute(arguments: [position.round, value.source, value.currency, day, value.value, value.fromPrices,
                                             PortfolioDatabase.saved(value.graded ?? [])])
                if db.changesCount > 0, !position.fetchingAll { changed = true }
            }
            try FeedPosition.advance(db, name, cursor: page.cursor, more: page.more) { round in
                let days = "SELECT source, currency, day, value, fromPrices, graded FROM portfolioDay WHERE round"
                changed = try !position.complete || Bool.fetchOne(db, sql: """
                    SELECT EXISTS (\(days) = :round EXCEPT \(days) <> :round) OR EXISTS (\(days) <> :round EXCEPT \(days) = :round)
                    """, arguments: ["round": round])!
                try db.execute(sql: "DELETE FROM portfolioDay WHERE round <> ?", arguments: [round])
            }
            return changed
        }
    }
}
