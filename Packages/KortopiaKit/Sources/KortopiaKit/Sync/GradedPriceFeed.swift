import Foundation
import GRDB

/// The prices for a company and a grade, of the cards in the portfolio. Kept with the portfolio, as they say what is in it.
///
/// A price stays when its card leaves the portfolio: all of them come again if the card does, also those that are gone by then.
struct GradedPriceFeed: Feed {
    struct Page: FeedPage {
        struct Price: Decodable, Sendable {
            var card: String, version: String, company: String, grade: String, source: String, currency: String, day: String
            var market: Int?, low: Int?
        }

        var cursor: String, more: Bool
        var prices: [Price]
    }

    let portfolio: PortfolioDatabase
    let data = SyncedData.gradedPrices
    let path = "/portfolio/graded-prices"
    /// As `ValueFeed`.
    let query = [URLQueryItem(name: "limit", value: "1000")]

    func cursor() async throws -> String? { try await portfolio.db.read { try FeedPosition.read($0, data.name).cursor } }
    func startOver() async throws { try await portfolio.db.write { try FeedPosition.startOver($0, data.name) } }

    func save(_ page: Page) async throws -> Bool {
        let name = data.name
        return try await portfolio.db.write { db in
            let round = try FeedPosition.read(db, name).round
            var changed = false
            for price in page.prices {
                let key: StatementArguments = [price.card, price.version, price.company, price.grade, price.source, price.currency]
                // Without an amount there is no price any more. One that says no day can't be shown, as the app tells which day a price is from.
                guard price.market ?? price.low != nil, let day = Day(price.day)?.number else {
                    try db.cachedStatement(sql: """
                        DELETE FROM gradedPrice WHERE cardID = ? AND version = ? AND company = ? AND grade = ? AND source = ? AND currency = ?
                        """).execute(arguments: key)
                    if db.changesCount > 0 { changed = true }
                    continue
                }
                let new: StatementArguments = [day, price.market, price.low]
                try db.cachedStatement(sql: """
                    INSERT INTO gradedPrice (cardID, version, company, grade, source, currency, day, market, low, round) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT DO UPDATE SET day = excluded.day, market = excluded.market, low = excluded.low
                    WHERE day <> excluded.day OR market IS NOT excluded.market OR low IS NOT excluded.low
                    """).execute(arguments: key + new + [round])
                if db.changesCount > 0 { changed = true }
                // That it came in this round is nothing to tell about.
                try db.cachedStatement(sql: """
                    UPDATE gradedPrice SET round = ? WHERE cardID = ? AND version = ? AND company = ? AND grade = ? AND source = ? AND currency = ?
                    """).execute(arguments: [round] + key)
            }
            try FeedPosition.advance(db, name, cursor: page.cursor, more: page.more) { round in
                try db.execute(sql: "DELETE FROM gradedPrice WHERE round <> ?", arguments: [round])
                if db.changesCount > 0 { changed = true }
            }
            return changed
        }
    }

    /// The server is from before there were any, maybe because it was put back to an older version. It doesn't count with them either then.
    func missing() async throws -> Bool? {
        let name = data.name
        return try await portfolio.db.write { db in
            try db.execute(sql: "DELETE FROM gradedPrice")
            let changed = db.changesCount > 0
            if try FeedPosition.read(db, name).cursor != nil { try FeedPosition.startOver(db, name) }
            return changed
        }
    }
}
