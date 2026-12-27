import Foundation
import GRDB

public enum PortfolioError: Error, Equatable {
    /// The database was written by a newer version of the app. It has not been touched.
    case newerVersion
    /// The database fails SQLite's integrity check. It has not been touched.
    case damaged
    case entryNotFound
}

/// The owner's portfolio and the last known prices. The device holds the only copy of the portfolio,
/// so nothing here ever answers a storage error by deleting data.
public final class PortfolioDatabase: Sendable {
    let queue: DatabaseQueue

    public convenience init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try self.init(queue: DatabaseQueue(path: url.path, configuration: Self.configuration))
    }

    /// For tests and previews.
    public static func inMemory() throws -> PortfolioDatabase {
        try PortfolioDatabase(queue: DatabaseQueue(configuration: configuration))
    }

    private init(queue: DatabaseQueue) throws {
        self.queue = queue
        // Look before writing anything.
        try queue.read { db in
            if try Self.migrator.hasBeenSuperseded(db) { throw PortfolioError.newerVersion }
            if try String.fetchOne(db, sql: "PRAGMA quick_check") != "ok" { throw PortfolioError.damaged }
        }
        try Self.migrator.migrate(queue)
    }

    private static var configuration: Configuration {
        var configuration = Configuration()
        // Makes a committed write survive power loss on Apple devices.
        configuration.prepareDatabase { try $0.execute(sql: "PRAGMA fullfsync = ON") }
        return configuration
    }

    /// Released migrations are never edited. A new one needs a new test fixture.
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "entry") { t in
                t.primaryKey("id", .text)
                t.column("cardID", .text).notNull()
                t.column("version", .text).notNull()
                t.column("quantity", .integer).notNull()
                t.column("addedAt", .double).notNull()
                t.column("updatedAt", .double).notNull()
                t.column("name", .text).notNull()
                t.column("number", .text).notNull()
                t.column("setID", .text).notNull()
                t.column("setName", .text).notNull()
                t.column("image", .text)
                t.column("versions", .text).notNull()
                t.uniqueKey(["cardID", "version"])
            }
            try db.create(table: "cardPrices") { t in
                t.primaryKey("cardID", .text)
                t.column("fetchedAt", .double).notNull()
                t.column("checkedAt", .double).notNull()
                t.column("prices", .text).notNull()
            }
        }
        return migrator
    }

    // MARK: Portfolio

    /// Newest first.
    public func entries() throws -> [PortfolioEntry] {
        try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM entry ORDER BY addedAt DESC, rowid DESC").map(Self.entry)
        }
    }

    /// Inserts, or raises the quantity of the entry with this card and version.
    @discardableResult
    public func add(_ card: SavedCard, version: String, quantity: Int = 1) throws -> PortfolioEntry {
        let quantity = max(quantity, 1)
        return try queue.write { db in
            let now = Date()
            guard var entry = try Self.entry(db, cardID: card.id, version: version) else {
                let entry = PortfolioEntry(card: card, version: version, quantity: quantity, addedAt: now, updatedAt: now)
                try Self.save(entry, db)
                return entry
            }
            entry.quantity += quantity
            entry.updatedAt = now
            try Self.save(entry, db)
            return entry
        }
    }

    /// 0 removes the entry and returns nil.
    @discardableResult
    public func setQuantity(_ quantity: Int, of entry: PortfolioEntry) throws -> PortfolioEntry? {
        try queue.write { db in
            if quantity <= 0 {
                try Self.delete(entry.id, db)
                return nil
            }
            guard var current = try Self.entry(db, id: entry.id) else { throw PortfolioError.entryNotFound }
            current.quantity = quantity
            current.updatedAt = Date()
            try Self.save(current, db)
            return current
        }
    }

    public func remove(_ entry: PortfolioEntry) throws {
        try queue.write { try Self.delete(entry.id, $0) }
    }

    /// Undo: puts back the entry exactly as given. If the same card and version has meanwhile got another entry,
    /// that one gets the earlier quantity instead.
    public func restore(_ entry: PortfolioEntry) throws {
        try queue.write { db in
            if var other = try Self.entry(db, cardID: entry.card.id, version: entry.version), other.id != entry.id {
                try Self.delete(entry.id, db)
                other.quantity = entry.quantity
                other.updatedAt = entry.updatedAt
                if other.quantity > 0 { try Self.save(other, db) } else { try Self.delete(other.id, db) }
            } else if entry.quantity > 0 {
                try Self.save(entry, db)
            } else {
                try Self.delete(entry.id, db)
            }
        }
    }

    /// Merges into an existing entry of that version; the returned entry is the one that remains.
    /// To undo, `restore` both entries as they were before.
    @discardableResult
    public func changeVersion(_ entry: PortfolioEntry, to version: String) throws -> PortfolioEntry {
        try queue.write { db in
            guard var current = try Self.entry(db, id: entry.id) else { throw PortfolioError.entryNotFound }
            if current.version == version { return current }
            if var other = try Self.entry(db, cardID: current.card.id, version: version) {
                other.quantity += current.quantity
                other.updatedAt = Date()
                try Self.delete(current.id, db)
                try Self.save(other, db)
                return other
            }
            current.version = version
            current.updatedAt = Date()
            try Self.save(current, db)
            return current
        }
    }

    private static func entry(_ db: Database, id: UUID) throws -> PortfolioEntry? {
        try Row.fetchOne(db, sql: "SELECT * FROM entry WHERE id = ?", arguments: [id.uuidString]).map(entry)
    }

    private static func entry(_ db: Database, cardID: String, version: String) throws -> PortfolioEntry? {
        try Row.fetchOne(db, sql: "SELECT * FROM entry WHERE cardID = ? AND version = ?",
                         arguments: [cardID, version]).map(entry)
    }

    private static func entry(_ row: Row) -> PortfolioEntry {
        let versions: String = row["versions"]
        let card = SavedCard(id: row["cardID"], name: row["name"], number: row["number"], setID: row["setID"],
                             setName: row["setName"], image: row["image"],
                             versions: (try? JSONDecoder().decode([String].self, from: Data(versions.utf8))) ?? [])
        // Dates are stored as seconds, so that they come back exactly.
        return PortfolioEntry(id: UUID(uuidString: row["id"]) ?? UUID(), card: card, version: row["version"],
                              quantity: row["quantity"],
                              addedAt: Date(timeIntervalSinceReferenceDate: row["addedAt"]),
                              updatedAt: Date(timeIntervalSinceReferenceDate: row["updatedAt"]))
    }

    private static func save(_ entry: PortfolioEntry, _ db: Database) throws {
        let card = entry.card
        let versions = String(decoding: try JSONEncoder().encode(card.versions), as: UTF8.self)
        try db.execute(sql: """
            INSERT INTO entry (id, cardID, version, quantity, addedAt, updatedAt,
                               name, number, setID, setName, image, versions)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET cardID = excluded.cardID, version = excluded.version,
                quantity = excluded.quantity, addedAt = excluded.addedAt, updatedAt = excluded.updatedAt,
                name = excluded.name, number = excluded.number, setID = excluded.setID,
                setName = excluded.setName, image = excluded.image, versions = excluded.versions
            """, arguments: [entry.id.uuidString, card.id, entry.version, entry.quantity,
                             entry.addedAt.timeIntervalSinceReferenceDate,
                             entry.updatedAt.timeIntervalSinceReferenceDate,
                             card.name, card.number, card.setID, card.setName, card.image, versions])
    }

    private static func delete(_ id: UUID, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM entry WHERE id = ?", arguments: [id.uuidString])
    }

    // MARK: Prices

    /// `checkedAt` is when the card was last asked about, which can be later than `fetchedAt`.
    func prices(_ cardIDs: [String]) throws -> [String: (prices: CardPrices, checkedAt: Date)] {
        try queue.read { db in
            var result: [String: (CardPrices, Date)] = [:]
            for id in cardIDs {
                result[id] = try Self.prices(db, id)
            }
            return result
        }
    }

    private static func prices(_ db: Database, _ cardID: String) throws -> (CardPrices, Date)? {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM cardPrices WHERE cardID = ?", arguments: [cardID])
        else { return nil }
        let json: String = row["prices"]
        guard let prices = try? JSONDecoder().decode([VersionPrice].self, from: Data(json.utf8)) else { return nil }
        return (CardPrices(cardID: cardID, fetchedAt: Date(timeIntervalSinceReferenceDate: row["fetchedAt"]),
                           prices: prices),
                Date(timeIntervalSinceReferenceDate: row["checkedAt"]))
    }

    /// Stores an answer and returns what is now stored. An answer without prices never replaces known ones.
    @discardableResult
    func store(_ answer: CardPrices) throws -> CardPrices {
        try queue.write { db in
            var kept = answer
            if answer.prices.isEmpty, let old = try Self.prices(db, answer.cardID)?.0, !old.prices.isEmpty {
                kept = old
            }
            let json = String(decoding: try JSONEncoder().encode(kept.prices), as: UTF8.self)
            try db.execute(sql: "INSERT OR REPLACE INTO cardPrices (cardID, fetchedAt, checkedAt, prices) VALUES (?, ?, ?, ?)",
                           arguments: [kept.cardID, kept.fetchedAt.timeIntervalSinceReferenceDate,
                                       answer.fetchedAt.timeIntervalSinceReferenceDate, json])
            return kept
        }
    }
}
