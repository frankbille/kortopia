import GRDB

/// How far the phone has come with one kind of data from the server. Saved in the same transaction as the data itself, so that a sync
/// can be cut off anywhere and go on from there.
///
/// When the server says "start over", everything is fetched once more on top of what is there. Each row that comes is marked with the
/// number of the round, and only when all has come do the unmarked ones count as gone. Until then the app shows what it had.
struct FeedPosition {
    /// From the last answer. Nil: begin from the start.
    var cursor: String?
    var round: Int
    /// Everything is being fetched, as the first time.
    var fetchingAll: Bool
    /// Everything has been fetched once.
    var complete: Bool

    static func create(_ db: Database) throws {
        try db.create(table: "feed") { t in
            t.primaryKey("name", .text)
            t.column("cursor", .text)
            t.column("round", .integer).notNull()
            t.column("fetchingAll", .boolean).notNull()
            t.column("complete", .boolean).notNull()
        }
    }

    static func read(_ db: Database, _ name: String) throws -> FeedPosition {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM feed WHERE name = ?", arguments: [name])
        else { return FeedPosition(cursor: nil, round: 1, fetchingAll: true, complete: false) }
        return FeedPosition(cursor: row["cursor"], round: row["round"], fetchingAll: row["fetchingAll"], complete: row["complete"])
    }

    func save(_ db: Database, _ name: String) throws {
        try db.execute(sql: "INSERT OR REPLACE INTO feed (name, cursor, round, fetchingAll, complete) VALUES (?, ?, ?, ?, ?)",
                       arguments: [name, cursor, round, fetchingAll, complete])
    }

    static func startOver(_ db: Database, _ name: String) throws {
        var position = try read(db, name)
        position.cursor = nil
        position.round += 1
        position.fetchingAll = true
        try position.save(db, name)
    }

    /// After a page is saved. `whenAllCame` runs when it was the last one of everything, to deal with the rows that didn't come.
    static func advance(_ db: Database, _ name: String, cursor: String, more: Bool, whenAllCame: (_ round: Int) throws -> Void) throws {
        var position = try read(db, name)
        position.cursor = cursor
        if !more {
            if position.fetchingAll { try whenAllCame(position.round) }
            position.fetchingAll = false
            position.complete = true
        }
        try position.save(db, name)
    }
}
