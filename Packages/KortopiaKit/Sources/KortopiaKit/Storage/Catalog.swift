import Foundation
import GRDB

/// A set, with its cards by their place in the list.
public struct CatalogSet: Hashable, Sendable {
    /// Language and set id, such as "en/sv01".
    public let id: String
    public let name: String
    /// Such as "2023-03-31".
    public let releaseDate: String?
    /// Printed set size, or 0 if the set doesn't print one.
    public let official: Int
    public let cards: [SavedCard]

    public init(id: String, name: String, releaseDate: String?, official: Int, cards: [SavedCard]) {
        (self.id, self.name, self.releaseDate, self.official, self.cards) = (id, name, releaseDate, official, cards)
    }
}

/// Which pictures there are of a card. The values are part of their addresses, and change when the picture does.
public struct CardPictures: Hashable, Sendable {
    public let small: String?
    public let large: String?
}

/// The server's cards and prices, as far as they have come. Only a copy: when the file can't be used, a new one is fetched.
///
/// In a file of its own, so that saving 25,000 cards never makes a change to the portfolio wait. Reading never waits for writing.
public final class Catalog: Sendable {
    let db: any DatabaseWriter

    /// Part of the file's name. Raise it when the tables change or more is to be kept of what the server sends: then all is fetched again.
    private static let version = 1

    public convenience init(folder: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "catalog-\(Self.version).sqlite"
        for old in try files.contentsOfDirectory(atPath: folder.path) where old.hasPrefix("catalog-") && !old.hasPrefix(name) {
            try? files.removeItem(at: folder.appending(path: old))
        }
        let path = folder.appending(path: name).path
        do {
            try self.init(path: path)
        } catch {
            for end in ["", "-wal", "-shm"] { try? files.removeItem(atPath: path + end) }
            try self.init(path: path)
        }
    }

    private convenience init(path: String) throws {
        var configuration = Configuration()
        // Behind the camera and everything the user does.
        configuration.qos = .utility
        try self.init(db: DatabasePool(path: path, configuration: configuration))
    }

    /// For tests and previews, and when there is no room for a file.
    public static func inMemory() -> Catalog { try! Catalog(db: DatabaseQueue()) }

    private init(db: any DatabaseWriter) throws {
        self.db = db
        try Self.migrator.migrate(db)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("tables") { db in
            try db.create(table: "cardSet") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("releaseDate", .text)
                t.column("official", .integer).notNull()
                t.column("round", .integer).notNull()
            }
            try db.create(table: "card") { t in
                t.primaryKey("id", .text)
                t.column("setID", .text).notNull().indexed()
                t.column("name", .text).notNull()
                t.column("number", .text).notNull()
                t.column("versions", .text).notNull()
                t.column("small", .text)
                t.column("large", .text)
                t.column("round", .integer).notNull()
            }
            // All sources and currencies the server has, although only prices in euro are shown.
            try db.create(table: "price", options: .withoutRowID) { t in
                t.column("cardID", .text).notNull()
                t.column("version", .text).notNull()
                t.column("source", .text).notNull()
                t.column("currency", .text).notNull()
                t.column("market", .integer)
                t.column("low", .integer)
                t.column("round", .integer).notNull()
                t.primaryKey(["cardID", "version", "source", "currency"])
            }
            try db.create(table: "priceDay") { t in
                t.column("source", .text).notNull()
                t.column("currency", .text).notNull()
                t.column("day", .text).notNull()
                t.primaryKey(["source", "currency"])
            }
            try FeedPosition.create(db)
        }
        // A migration of its own, and the file's `version` stays: it only adds a table, so nothing needs to be fetched again.
        migrator.registerMigration("rates") { db in
            // One row: the latest answer, and its tag to ask with.
            try db.create(table: "rates") { t in
                t.primaryKey("id", .integer)
                t.column("answer", .text).notNull()
                t.column("tag", .text)
            }
        }
        // What the scanner needs to know of a card. A migration too, so that all there was, also the prices, is still shown offline.
        migrator.registerMigration("cardsForScanner") { db in
            try db.alter(table: "card") { t in
                t.add(column: "printed", .text)
                t.add(column: "illustrator", .text)
                t.add(column: "reprinted", .boolean).notNull().defaults(to: false)
                t.add(column: "stamped", .boolean).notNull().defaults(to: false)
            }
            // To count the cards that have a picture without reading them.
            try db.execute(sql: "CREATE INDEX cardWithPicture ON card(id) WHERE large IS NOT NULL")
            // The new columns are empty until the English cards have come again, on top of what is there.
            try FeedPosition.startOver(db, "cards")
            try db.execute(sql: "UPDATE feed SET complete = 0 WHERE name = 'cards'")
        }
        return migrator
    }

    public func close() { try? db.close() }

    // MARK: Reading

    // What can't be read is as if it hadn't come yet.

    public func card(_ id: String) -> SavedCard? {
        try? db.read { db -> SavedCard? in
            try Row.fetchOne(db, sql: "\(Self.cards) WHERE card.id = ?", arguments: [id]).map(Self.card)
        }
    }

    public func set(_ id: String) -> CatalogSet? {
        try? db.read { db -> CatalogSet? in
            guard let set = try Row.fetchOne(db, sql: "SELECT * FROM cardSet WHERE id = ?", arguments: [id]) else { return nil }
            let cards = try Row.fetchAll(db, sql: "\(Self.cards) WHERE card.setID = ? ORDER BY card.id", arguments: [id]).map(Self.card)
            return CatalogSet(id: id, name: set["name"], releaseDate: set["releaseDate"], official: set["official"], cards: cards)
        }
    }

    /// The set's release date, such as "2023-03-31". Nil when the set isn't known or has none.
    public func releaseDate(ofSet id: String) -> String? {
        try? db.read { db -> String? in
            guard let row = try Row.fetchOne(db, sql: "SELECT releaseDate FROM cardSet WHERE id = ?", arguments: [id]) else { return nil }
            return row["releaseDate"]
        }
    }

    /// Every card there is, in all languages, without holding up the caller: there are tens of thousands.
    public func allCards() async -> [SavedCard] {
        (try? await db.read { db in
            // Most cards have the same few versions, and decoding is slow.
            var decoded: [String: [String]] = [:]
            var cards: [SavedCard] = []
            let rows = try Row.fetchCursor(db, sql: Self.cards)
            while let row = try rows.next() {
                cards.append(Self.card(row) { text in
                    if let known = decoded[text] { return known }
                    let versions = PortfolioDatabase.decode(text)
                    decoded[text] = versions
                    return versions
                })
            }
            return cards
        }) ?? []
    }

    public func pictures(_ cardID: String) -> CardPictures? {
        try? db.read { db -> CardPictures? in
            try Row.fetchOne(db.cachedStatement(sql: "SELECT small, large FROM card WHERE id = ?"), arguments: [cardID])
                .map { CardPictures(small: $0["small"], large: $0["large"]) }
        }
    }

    /// In euro. Cards without a price are left out.
    public func prices(_ cardIDs: [String]) -> [String: CardPrices] { (try? db.read { try Self.prices($0, cardIDs) }) ?? [:] }

    /// The same without holding up the caller.
    public func currentPrices(_ cardIDs: [String]) async -> [String: CardPrices] { (try? await db.read { try Self.prices($0, cardIDs) }) ?? [:] }

    /// Whether everything has come once, in all languages: what isn't here then isn't on the server either.
    public func isComplete(_ data: SyncedData) -> Bool {
        // Only cards and prices come by language.
        guard data == .cards || data == .prices else { return complete([data.name]) }
        return complete(Set(CardLanguage.all.map { CardLanguage.position(data.name, of: $0) }))
    }

    /// The same for the cards or prices of one language.
    public func isComplete(_ data: SyncedData, language: String) -> Bool { complete([CardLanguage.position(data.name, of: language)]) }

    private func complete(_ names: Set<String>) -> Bool {
        (try? db.read { db in try names.allSatisfy { try FeedPosition.read(db, $0).complete } }) ?? false
    }

    /// How many cards there are, and the English set that came out last: of several from one day the largest.
    public func summary() async -> (cards: Int, newestSet: String?)? {
        let ids = CardLanguage.ids(of: CardLanguage.all[0])
        return try? await db.read { db in
            let newest = try String.fetchOne(db, sql: """
                SELECT name FROM cardSet WHERE id >= ? AND id < ? AND releaseDate IS NOT NULL
                ORDER BY releaseDate DESC, (SELECT COUNT(*) FROM card WHERE setID = cardSet.id) DESC LIMIT 1
                """, arguments: [ids.from, ids.below])
            return (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM card") ?? 0, newest)
        }
    }

    /// Nil: none have come.
    public func rates() -> ExchangeRates? { try? db.read { try Self.savedRates($0).rates } }

    /// The same without holding up the caller.
    public func currentRates() async -> ExchangeRates? { try? await db.read { try Self.savedRates($0).rates } }

    /// The rates and the tag to ask the server with. No tag without rates that can be read, or it would never send them again.
    func ratesAndTag() async throws -> (rates: ExchangeRates?, tag: String?) { try await db.read { try Self.savedRates($0) } }

    private static func savedRates(_ db: Database) throws -> (rates: ExchangeRates?, tag: String?) {
        guard let row = try Row.fetchOne(db, sql: "SELECT answer, tag FROM rates"),
              let rates = try? JSONDecoder().decode(ExchangeRates.self, from: Data((row["answer"] as String).utf8)) else { return (nil, nil) }
        return (rates, row["tag"])
    }

    // MARK: Writing

    /// Whether they are other rates than before.
    func save(_ rates: ExchangeRates, tag: String?) async throws -> Bool {
        try await db.write { db in
            let before = try Self.savedRates(db).rates
            try Self.write(db, rates, tag: tag)
            return rates != before
        }
    }

    private static func write(_ db: Database, _ rates: ExchangeRates, tag: String?) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO rates VALUES (1, ?, ?)", arguments: [String(decoding: JSONEncoder().encode(rates), as: UTF8.self), tag])
    }

    private static let cards = """
        SELECT card.*, cardSet.name AS setName, cardSet.official FROM card LEFT JOIN cardSet ON cardSet.id = card.setID
        """

    private static func card(_ row: Row) -> SavedCard { card(row, versions: PortfolioDatabase.decode) }

    private static func card(_ row: Row, versions decode: (String) -> [String]) -> SavedCard {
        let set: String = row["setID"], versions: String = row["versions"], number: String = row["number"]
        let setID = String(set.drop { $0 != "/" }.dropFirst())
        return SavedCard(id: row["id"], name: row["name"], number: shown(number, official: row["official"] ?? 0), setID: setID,
                         setName: row["setName"] ?? setID, versions: decode(versions))
    }

    /// As the scanner's `Card.displayNumber`.
    static func shown(_ number: String, official: Int) -> String {
        official > 0 && number.first?.isNumber == true ? "\(number)/\(String(format: "%03d", official))" : "#\(number)"
    }

    private static func prices(_ db: Database, _ cardIDs: [String]) throws -> [String: CardPrices] {
        let days = try Dictionary(Row.fetchAll(db, sql: "SELECT source, day FROM priceDay WHERE currency = 'EUR'").map { ($0["source"] as String, $0["day"] as String) }) { a, _ in a }
        // Cardmarket's first, if there should be others.
        let statement = try db.makeStatement(sql: """
            SELECT version, source, market, low FROM price WHERE cardID = ? AND currency = 'EUR' ORDER BY source <> 'cardmarket', source, version
            """)
        var found: [String: CardPrices] = [:]
        for id in Set(cardIDs) {
            let rows = try Row.fetchAll(statement, arguments: [id])
            guard let source: String = rows.first?["source"] else { continue }
            func euro(_ cents: Int?) -> Double? { cents.map { Double($0) / 100 } }
            found[id] = CardPrices(cardID: id, day: days[source], prices: rows.filter { $0["source"] == source }.map {
                VersionPrice(version: $0["version"], eur: euro($0["market"]), eurLow: euro($0["low"]))
            })
        }
        return found
    }

    // MARK: For previews and tests

    public func store(_ set: CatalogSet) throws {
        try db.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO cardSet VALUES (?, ?, ?, ?, 1)", arguments: [set.id, set.name, set.releaseDate, set.official])
            for card in set.cards {
                // "001/198" and "#044" back to how the server has it.
                let number = card.number.hasPrefix("#") ? String(card.number.dropFirst()) : String(card.number.prefix { $0 != "/" })
                try db.execute(sql: "INSERT OR REPLACE INTO card (id, setID, name, number, versions, small, large, round) VALUES (?, ?, ?, ?, ?, 'preview', 'preview', 1)",
                               arguments: [card.id, set.id, card.name, number, String(decoding: JSONEncoder().encode(card.versions), as: UTF8.self)])
            }
        }
    }

    public func store(_ rates: ExchangeRates) throws {
        try db.write { try Self.write($0, rates, tag: nil) }
    }

    public func store(_ prices: CardPrices) throws {
        try db.write { db in
            for price in prices.prices {
                func cents(_ euro: Double?) -> Int? { euro.map { Int(($0 * 100).rounded()) } }
                try db.execute(sql: "INSERT OR REPLACE INTO price VALUES (?, ?, 'cardmarket', 'EUR', ?, ?, 1)",
                               arguments: [prices.cardID, price.version, cents(price.eur), cents(price.eurLow)])
            }
            if let day = prices.day { try db.execute(sql: "INSERT OR REPLACE INTO priceDay VALUES ('cardmarket', 'EUR', ?)", arguments: [day]) }
        }
    }

    /// As when all of it has come from the server.
    public func markComplete() throws {
        try db.write { db in
            for data in [SyncedData.prices, .cards] {
                for language in CardLanguage.all {
                    try FeedPosition(cursor: nil, round: 1, fetchingAll: false, complete: true).save(db, CardLanguage.position(data.name, of: language))
                }
            }
        }
    }
}

extension SyncedData {
    var name: String {
        switch self {
        case .portfolio: PortfolioDatabase.feed
        case .prices: "prices"
        case .cards: "cards"
        case .fingerprints: "fingerprints"
        case .values: "values"
        case .rates: "rates"
        }
    }
}
