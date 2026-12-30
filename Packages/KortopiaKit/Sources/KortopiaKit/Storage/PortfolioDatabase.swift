import Foundation
import GRDB

public enum PortfolioError: Error, Equatable {
    /// The database was written by a newer version of the app. It has not been touched.
    case newerVersion
    /// The database fails SQLite's integrity check. It has not been touched.
    case damaged
    /// It belongs to somebody else than the one who is signed in. It has not been touched.
    case anotherUser
    /// A copy is gone, or isn't as it was shown. Nothing was changed.
    case changed
}

/// A copy as the user saw it when they said what to do with it.
public struct ShownCopy: Hashable, Sendable {
    public let id, cardID, version, condition: String

    public init(id: String, cardID: String, version: String, condition: String) {
        (self.id, self.cardID, self.version, self.condition) = (id, cardID, version, condition)
    }
}

/// What can be done to copies.
public enum CopyChange: Hashable, Sendable {
    /// "" removes the condition.
    case version(String), condition(String), remove
}

/// One user's portfolio: a row for each physical copy, and a queue of what was done here and hasn't reached the server. Also what it was worth
/// each day, which is only a copy of what the server has.
///
/// **A change and its place in the queue are saved in the same transaction**, so there is never one without the other. The queue may be the only
/// place a change exists, so nothing here ever answers a storage error by deleting data.
public final class PortfolioDatabase: Sendable {
    let db: any DatabaseWriter
    static let feed = "portfolio"
    /// The most changes in one request. The server takes 5,000, and a body of 8 MB.
    static let mostChanges = 1000
    /// Few enough copies in an answer that saving them never keeps somebody waiting who adds a card meanwhile.
    static let mostCopies = 500

    /// - Parameter owner: the server's id for the user. The first one is written in the database, and from then on nobody else can open it.
    public convenience init(url: URL, owner: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) { try Self.look(url, owner: owner) }
        // A pool, so that reading never waits for a sync that writes.
        let pool = try DatabasePool(path: url.path)
        try pool.writeWithoutTransaction { db in
            // Makes a committed write survive power loss on Apple devices.
            try db.execute(sql: "PRAGMA synchronous = FULL; PRAGMA fullfsync = ON")
        }
        try self.init(db: pool, owner: owner)
    }

    /// For tests and previews.
    public static func inMemory(owner: String = "nobody") throws -> PortfolioDatabase {
        try PortfolioDatabase(db: DatabaseQueue(), owner: owner)
    }

    private init(db: any DatabaseWriter, owner: String) throws {
        self.db = db
        try Self.migrator.migrate(db)
        try db.write { db in
            let known = try String.fetchOne(db, sql: "SELECT user FROM owner")
            if known == nil { try db.execute(sql: "INSERT INTO owner (user) VALUES (?)", arguments: [owner]) }
            if let known, known != owner { throw PortfolioError.anotherUser }
        }
    }

    /// Before anything is written, not even what opening a database writes.
    private static func look(_ url: URL, owner: String) throws {
        // Without this file beside it, as in a copy of the database, SQLite can't open it only to read. An empty one says nothing.
        let log = url.path + "-wal"
        if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil) }
        var configuration = Configuration()
        configuration.readonly = true
        try DatabaseQueue(path: url.path, configuration: configuration).read { db in
            if try String.fetchOne(db, sql: "PRAGMA quick_check") != "ok" { throw PortfolioError.damaged }
            if try migrator.hasBeenSuperseded(db) { throw PortfolioError.newerVersion }
            if try db.tableExists("owner"), let known = try String.fetchOne(db, sql: "SELECT user FROM owner"), known != owner {
                throw PortfolioError.anotherUser
            }
        }
    }

    /// Nothing more can be saved, also not by an answer that is still on its way.
    public func close() { try? db.close() }

    /// Released migrations are never edited. A new one needs a new test fixture.
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "owner") { t in t.column("user", .text).notNull() }
            try db.create(table: "copy") { t in
                t.primaryKey("id", .text)
                t.column("cardID", .text).notNull().indexed()
                t.column("version", .text).notNull()
                t.column("condition", .text).notNull()
                t.column("addedAt", .integer).notNull()
                t.column("name", .text).notNull()
                t.column("number", .text).notNull()
                t.column("setID", .text).notNull()
                t.column("setName", .text).notNull()
                t.column("versions", .text).notNull()
                // The server has said that it has this copy.
                t.column("onServer", .boolean).notNull()
                t.column("round", .integer).notNull()
            }
            try db.create(table: "change") { t in
                t.autoIncrementedPrimaryKey("place")
                t.column("id", .text).notNull().unique()
                t.column("type", .text).notNull()
                t.column("copy", .text).notNull().indexed()
                t.column("card", .text)
                t.column("version", .text)
                t.column("condition", .text)
                t.column("at", .integer).notNull()
            }
            try FeedPosition.create(db)
        }
        migrator.registerMigration("v2") { db in
            try db.create(table: "conditionShare") { t in
                t.primaryKey("condition", .text)
                t.column("percent", .integer).notNull()
            }
        }
        migrator.registerMigration("v3") { db in
            try db.create(table: "portfolioDay", options: .withoutRowID) { t in
                t.column("source", .text).notNull()
                t.column("currency", .text).notNull()
                t.column("day", .integer).notNull()
                t.column("value", .integer).notNull()
                t.column("fromPrices", .integer)
                t.column("round", .integer).notNull()
                t.primaryKey(["source", "currency", "day"])
            }
        }
        // In the user's own database: it goes when they sign out, and a trade that is done can change it and the portfolio in one transaction.
        migrator.registerMigration("v4") { db in
            try db.create(table: "tradeCard") { t in
                t.primaryKey("id", .text)
                t.column("side", .text).notNull()
                t.column("cardID", .text).notNull()
                t.column("name", .text).notNull()
                t.column("number", .text).notNull()
                t.column("setID", .text).notNull()
                t.column("setName", .text).notNull()
                t.column("versions", .text).notNull()
                t.column("version", .text).notNull()
                t.column("condition", .text).notNull()
                t.column("copy", .text)
                t.column("versionChosen", .boolean).notNull()
                t.column("conditionChosen", .boolean).notNull()
                t.column("numberOnly", .boolean).notNull()
                t.column("place", .integer).notNull()
            }
        }
        return migrator
    }

    // MARK: Reading

    /// Newest first.
    public func entries() throws -> [PortfolioEntry] { try db.read { try Self.entries($0) } }

    /// The same without holding up the caller.
    public func currentEntries() async throws -> [PortfolioEntry] { try await db.read { try Self.entries($0) } }

    /// The entries of these cards, newest first.
    public func entries(of cardIDs: Set<String>) throws -> [PortfolioEntry] {
        try db.read { db in
            try Self.entries(db, where: "WHERE cardID IN (\(databaseQuestionMarks(count: cardIDs.count)))", StatementArguments(Array(cardIDs)))
        }
    }

    /// What a copy in each condition is worth of the usual price. None before the server has said.
    public func shares() throws -> ConditionShares { try db.read { try Self.shares($0) } }

    private static func shares(_ db: Database) throws -> ConditionShares {
        let rows = try Row.fetchAll(db, sql: "SELECT condition, percent FROM conditionShare")
        return ConditionShares(Dictionary(uniqueKeysWithValues: rows.map { ($0["condition"], $0["percent"]) }))
    }

    /// In place of the ones from before. Whether they became others.
    @discardableResult
    static func save(_ db: Database, _ shares: ConditionShares) throws -> Bool {
        guard try self.shares(db) != shares else { return false }
        try db.execute(sql: "DELETE FROM conditionShare")
        for (condition, percent) in shares.percent {
            try db.execute(sql: "INSERT INTO conditionShare (condition, percent) VALUES (?, ?)", arguments: [condition, percent])
        }
        return true
    }

    /// Cards with something that hasn't reached the server.
    public func unsent() throws -> Int {
        try db.read { db in
            // While everything is fetched once more, the server may have lost what hasn't come yet.
            let position = try FeedPosition.read(db, Self.feed), again = position.fetchingAll && position.complete
            return try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM (SELECT copy FROM change UNION SELECT id FROM copy WHERE NOT onServer OR (? AND round <> ?))
                """, arguments: [again, position.round])!
        }
    }

    /// The whole portfolio has been fetched once, so what is here is what there is.
    public func isComplete() throws -> Bool { try db.read { try FeedPosition.read($0, Self.feed).complete } }

    private static func entries(_ db: Database, where condition: String = "", _ arguments: StatementArguments = []) throws -> [PortfolioEntry] {
        var found: [PortfolioEntry.ID: (card: SavedCard, copies: [PortfolioCopy])] = [:]
        // Most cards have the same few versions.
        var versions: [String: [String]] = [:]
        let rows = try Row.fetchCursor(db, sql: "SELECT *, rowid AS row FROM copy \(condition) ORDER BY addedAt DESC, row DESC", arguments: arguments)
        while let row = try rows.next() {
            let copy = PortfolioCopy(id: row["id"], addedAt: Date(milliseconds: row["addedAt"]), condition: row["condition"],
                                     row: row["row"])
            let id = PortfolioEntry.ID(cardID: row["cardID"], version: row["version"])
            if found[id] == nil {
                let text: String = row["versions"]
                if versions[text] == nil { versions[text] = decode(text) }
                found[id] = (SavedCard(id: id.cardID, name: row["name"], number: row["number"], setID: row["setID"], setName: row["setName"],
                                       versions: versions[text]!), [])
            }
            found[id]!.copies.append(copy)
        }
        return found.map { PortfolioEntry(card: $1.card, version: $0.version, copies: $1.copies) }.sorted(by: PortfolioEntry.isNewer)
    }

    static func decode(_ versions: String) -> [String] { (try? JSONDecoder().decode([String].self, from: Data(versions.utf8))) ?? [] }

    // MARK: The value of each day

    /// Oldest first, in euro. None until all of them have come once: half a history would show changes that never were.
    public func days() throws -> [PortfolioDay] { try db.read { try Self.days($0) } }

    /// The same without holding up the caller.
    public func currentDays() async throws -> [PortfolioDay] { try await db.read { try Self.days($0) } }

    private static func days(_ db: Database) throws -> [PortfolioDay] {
        guard try FeedPosition.read(db, SyncedData.values.name).complete else { return [] }
        let rows = try Row.fetchAll(db, sql: "SELECT day, value, fromPrices FROM portfolioDay WHERE source = 'cardmarket' AND currency = 'EUR' ORDER BY day")
        return rows.map { PortfolioDay(day: Day(number: $0["day"]), value: $0["value"], fromPrices: $0["fromPrices"]) }
    }

    /// For previews and tests: these in place of all there were, as when they have come from the server.
    public func store(_ days: [PortfolioDay]) throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM portfolioDay")
            for day in days {
                try db.cachedStatement(sql: "INSERT INTO portfolioDay (source, currency, day, value, fromPrices, round) VALUES ('cardmarket', 'EUR', ?, ?, ?, 1)")
                    .execute(arguments: [day.day.number, day.value, day.fromPrices])
            }
            try FeedPosition(cursor: nil, round: 1, fetchingAll: false, complete: true).save(db, SyncedData.values.name)
        }
    }

    // MARK: Changes made here

    // They are about copies and never about a number of them: "one less" of what was on the screen stays right, whatever another device
    // did in the meantime.

    /// The new copies, in the order they were added.
    @discardableResult
    public func add(_ card: SavedCard, version: String, condition: String = "", count: Int = 1, at time: Date = Date()) throws -> [String] {
        let ids = (0..<count).map { _ in Self.newID() }
        try db.write { db in
            let round = try FeedPosition.read(db, Self.feed).round
            for id in ids {
                try Self.save(db, PortfolioAnswer.Copy(id: id, card: card, version: version, condition: condition, addedAt: time.milliseconds),
                              onServer: false, round: round)
                try Self.queue(db, PortfolioChange(id: Self.newID(), type: .add, copy: id, card: card, version: version,
                                                   condition: condition.isEmpty ? nil : condition, at: time.milliseconds))
            }
        }
        return ids
    }

    /// Those that are already gone are left out.
    public func remove(_ copies: [String], at time: Date = Date()) throws {
        try db.write { db in
            for id in copies { try Self.apply(db, .remove, to: id, at: time.milliseconds) }
        }
    }

    public func change(_ copies: [String], to version: String, at time: Date = Date()) throws {
        try db.write { db in
            for id in copies { try Self.apply(db, .version(version), to: id, at: time.milliseconds) }
        }
    }

    /// "" removes the condition.
    public func change(_ copies: [String], condition: String, at time: Date = Date()) throws {
        try db.write { db in
            for id in copies { try Self.apply(db, .condition(condition), to: id, at: time.milliseconds) }
        }
    }

    /// All of it or nothing, also in the queue. Throws `PortfolioError.changed`, and does nothing, if a copy is gone or isn't as it was shown.
    public func change(_ copies: [ShownCopy], _ change: CopyChange, at time: Date = Date()) throws {
        try db.write { db in
            guard Set(copies.map(\.id)).count == copies.count else { throw PortfolioError.changed }
            // All are looked at before anything is written.
            for copy in copies where try Self.row(db, of: copy) == nil { throw PortfolioError.changed }
            for copy in copies { try Self.apply(db, change, to: copy.id, at: time.milliseconds) }
        }
    }

    /// Every column of a copy and the rowid. Nil if it is gone or isn't as it was shown.
    static func row(_ db: Database, of copy: ShownCopy) throws -> Row? {
        guard let row = try Row.fetchOne(db, sql: "SELECT rowid, * FROM copy WHERE id = ?", arguments: [copy.id]),
              row["cardID"] as String == copy.cardID, row["version"] as String == copy.version, row["condition"] as String == copy.condition
        else { return nil }
        return row
    }

    /// Nothing is queued when the copy is gone, or already is like that.
    private static func apply(_ db: Database, _ change: CopyChange, to id: String, at: Int64) throws {
        let queued: PortfolioChange
        switch change {
        case .version(let version):
            try db.execute(sql: "UPDATE copy SET version = ? WHERE id = ? AND version <> ?", arguments: [version, id, version])
            queued = PortfolioChange(id: newID(), type: .change, copy: id, version: version, at: at)
        case .condition(let condition):
            try db.execute(sql: "UPDATE copy SET condition = ? WHERE id = ? AND condition <> ?", arguments: [condition, id, condition])
            queued = PortfolioChange(id: newID(), type: .change, copy: id, condition: condition, at: at)
        case .remove:
            try db.execute(sql: "DELETE FROM copy WHERE id = ?", arguments: [id])
            queued = PortfolioChange(id: newID(), type: .remove, copy: id, at: at)
        }
        if db.changesCount > 0 { try queue(db, queued) }
    }

    /// For previews: as if the server had it all.
    func pretendSent() throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM change")
            try db.execute(sql: "UPDATE copy SET onServer = 1")
            try FeedPosition(cursor: nil, round: 1, fetchingAll: false, complete: true).save(db, Self.feed)
        }
    }

    static func newID() -> String { UUID().uuidString.lowercased() }

    static func queue(_ db: Database, _ change: PortfolioChange) throws {
        let card = try change.card.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        try db.execute(sql: "INSERT INTO change (id, type, copy, card, version, condition, at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                       arguments: [change.id, change.type.rawValue, change.copy, card, change.version, change.condition, change.at])
    }

    static func save(_ db: Database, _ copy: PortfolioAnswer.Copy, onServer: Bool, round: Int) throws {
        let card = copy.card
        // An update, not a replacement: a copy keeps its row, and so its place among those from the same moment.
        try db.execute(sql: """
            INSERT INTO copy (id, cardID, version, condition, addedAt, name, number, setID, setName, versions, onServer, round)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET cardID = excluded.cardID, version = excluded.version, condition = excluded.condition,
                addedAt = excluded.addedAt, name = excluded.name, number = excluded.number, setID = excluded.setID,
                setName = excluded.setName, versions = excluded.versions, onServer = excluded.onServer, round = excluded.round
            """, arguments: [copy.id.lowercased(), card.id, copy.version, copy.condition, copy.addedAt, card.name, card.number, card.setID, card.setName,
                             String(decoding: try JSONEncoder().encode(card.versions), as: UTF8.self), onServer, round])
    }

    // MARK: The sync

    /// What to send now. While everything is being fetched nothing is sent: what the server lacks is only known afterwards.
    ///
    /// An "add" has a new id each time. The answer to it tells if another device has removed the copy, and the server only says so for a change
    /// it hasn't seen: with the same id, a copy whose first answer got lost would stay here for ever. It isn't added twice, as the copy's id
    /// is the same.
    func nextRequest() async throws -> PortfolioRequest {
        try await db.write { db in
            let position = try FeedPosition.read(db, Self.feed)
            if !position.fetchingAll {
                for place in try Int64.fetchAll(db, sql: "SELECT place FROM (SELECT place, type FROM change ORDER BY place LIMIT \(Self.mostChanges)) WHERE type = 'add'") {
                    try db.execute(sql: "UPDATE change SET id = ? WHERE place = ?", arguments: [Self.newID(), place])
                }
            }
            var changes = position.fetchingAll ? [] : try Self.changes(db, where: "ORDER BY place LIMIT \(Self.mostChanges + 1)")
            // What was done in one go has one time and goes in one request, as the server saves each request by itself. Unless it fills one.
            if changes.count > Self.mostChanges {
                let next = changes[Self.mostChanges].at
                let start = changes[..<Self.mostChanges].lastIndex { $0.at != next }.map { $0 + 1 } ?? 0
                changes.removeSubrange((start > 0 ? start : Self.mostChanges)...)
            }
            // A "restore" is never in the same request as the removal it undoes. The server sends a copy that ends as it began to nobody, and
            // what it has to say about this one may have come while the copy was gone here, and been passed over.
            var removals: Set<String> = []
            if let cut = changes.firstIndex(where: { change in
                if change.type == .remove { removals.insert(change.copy) }
                return change.type == .restore && removals.contains(change.copy)
            }) {
                changes.removeSubrange(cut...)
            }
            return PortfolioRequest(cursor: position.cursor, limit: Self.mostCopies, changes: changes)
        }
    }

    /// There is something to send, or everything has to be fetched again.
    func isBehind() async throws -> Bool {
        try await db.read { db in
            try FeedPosition.read(db, Self.feed).fetchingAll || Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM change)")!
        }
    }

    func startOver() async throws { try await db.write { try FeedPosition.startOver($0, Self.feed) } }

    /// Saves an answer to `request`, all of it or nothing. Whether the portfolio became another one.
    ///
    /// **The rule for what was changed in two places:** the server's word counts, and then what has been done here since the request was made is
    /// done again on top of it. The server does the same with it when it gets there, so both end with the same.
    func save(_ answer: PortfolioAnswer, to request: PortfolioRequest) async throws -> Bool {
        try await db.write { db in
            let before = db.totalChangesCount
            var lost = false
            for refused in answer.refused {
                guard let change = try Self.changes(db, where: "WHERE id = ?", [refused.id.lowercased()]).first else { continue }
                // A refused "add" leaves a copy that is only here, which `unsent` counts. If anything else is refused for a copy that is here,
                // the two disagree about it: then everything is compared.
                if change.type != .add, try Self.exists(db, change.copy) { lost = true }
            }
            for change in request.changes { try db.execute(sql: "DELETE FROM change WHERE id = ?", arguments: [change.id]) }
            let queueOnly = db.totalChangesCount - before

            let round = try FeedPosition.read(db, Self.feed).round
            for copy in answer.copies {
                let id = copy.id.lowercased()
                var now = copy, gone = false
                for change in try Self.changes(db, where: "WHERE copy = ? ORDER BY place", [id]) {
                    switch change.type {
                    case .add: break // it is there
                    case .change:
                        if let version = change.version { now.version = version }
                        if let condition = change.condition { now.condition = condition }
                    case .remove: gone = true
                    case .restore: gone = false
                    }
                }
                if !gone { try Self.save(db, now, onServer: true, round: round) }
            }
            // Gone, unless a "restore" waits: it was made while the removal was on its way, and brings the copy back on the server too. Anything
            // else that waits for such a copy changes nothing there.
            for id in answer.removed {
                try db.execute(sql: "DELETE FROM copy WHERE id = ? AND NOT EXISTS (SELECT 1 FROM change WHERE copy = copy.id AND type = 'restore')",
                               arguments: [id.lowercased()])
            }
            let changed = db.totalChangesCount - before > queueOnly

            try FeedPosition.advance(db, Self.feed, cursor: answer.cursor, more: answer.more) { round in
                // The server doesn't have these. Each is added as it is now, with the id it had. What was changed about it is sent after that all
                // the same: another device can have added the copy first, and then the "add" does nothing. The server may also have it as
                // removed, and then only the "restore" brings it back. A removal that waits for a copy that is here was undone by such a
                // "restore", and is sent before it, so that the server has something to tell about the copy.
                for copy in try Self.copies(db, where: "WHERE round <> ? OR NOT onServer", [round]) {
                    let waiting = try Self.changes(db, where: "WHERE copy = ? AND type <> 'add' ORDER BY place", [copy.id])
                    try db.execute(sql: "DELETE FROM change WHERE copy = ?", arguments: [copy.id])
                    try Self.queue(db, PortfolioChange(id: Self.newID(), type: .add, copy: copy.id, card: copy.card, version: copy.version,
                                                       condition: copy.condition.isEmpty ? nil : copy.condition, at: copy.addedAt))
                    for change in waiting { try Self.queue(db, change) }
                }
                try db.execute(sql: "UPDATE copy SET onServer = 0, round = ? WHERE round <> ?", arguments: [round, round])
                // The server does nothing for a change it has seen, although the answer to it may never have reached us. What came just now
                // has it already, or something later, so without new ids the two could end with something different.
                for place in try Int64.fetchAll(db, sql: "SELECT place FROM change") {
                    try db.execute(sql: "UPDATE change SET id = ? WHERE place = ?", arguments: [Self.newID(), place])
                }
            }
            if lost { try FeedPosition.startOver(db, Self.feed) }
            let otherShares = try Self.save(db, ConditionShares(answer.conditionShares ?? [:]))
            return changed || otherShares
        }
    }

    static func exists(_ db: Database, _ copy: String) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM copy WHERE id = ?)", arguments: [copy])!
    }

    private static func copies(_ db: Database, where condition: String, _ arguments: StatementArguments) throws -> [PortfolioAnswer.Copy] {
        try Row.fetchAll(db, sql: "SELECT * FROM copy \(condition) ORDER BY addedAt, rowid", arguments: arguments).map { row in
            PortfolioAnswer.Copy(id: row["id"], card: SavedCard(id: row["cardID"], name: row["name"], number: row["number"], setID: row["setID"],
                                                                setName: row["setName"], versions: decode(row["versions"])),
                                 version: row["version"], condition: row["condition"], addedAt: row["addedAt"])
        }
    }

    private static func changes(_ db: Database, where condition: String, _ arguments: StatementArguments = []) throws -> [PortfolioChange] {
        try Row.fetchAll(db, sql: "SELECT * FROM change \(condition)", arguments: arguments).map { row in
            let card: String? = row["card"]
            return PortfolioChange(id: row["id"], type: PortfolioChange.Kind(rawValue: row["type"])!, copy: row["copy"],
                                   card: try card.map { try JSONDecoder().decode(SavedCard.self, from: Data($0.utf8)) },
                                   version: row["version"], condition: row["condition"], at: row["at"])
        }
    }
}
