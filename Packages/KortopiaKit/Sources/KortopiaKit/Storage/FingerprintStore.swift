import Foundation
import GRDB
import os

/// How far the fingerprints of one language have come, in cards.
public struct FingerprintProgress: Hashable, Sendable {
    public let come: Int
    /// The cards with a large picture, as far as the cards have come.
    public let expected: Int
}

/// The server's fingerprints for the scanner. Only a copy, one per server.
///
///     fingerprints-<method>/
///         fingerprints.sqlite    which rows are whose, how many are saved, and how far each language has come
///         <language>.prints      3,072 bytes for each, back to back
///
/// The scanner maps the `.prints` files while new ones are added. So a saved row is never written over or moved: new ones go after the
/// last, and tidying up makes another file. Otherwise the scanner could take one card for another in the middle of a search.
public final class FingerprintStore: Sendable {
    /// Of one fingerprint.
    public static let bytes = 3072

    /// How they are made. Two of different methods can't be compared.
    public let method: String
    public let folder: URL
    let db: DatabasePool
    private let writer: RowFile.Write
    /// The languages that the server last said it has none for.
    private let none = OSAllocatedUnfairLock(initialState: Set<String>())

    /// - Parameter folder: the server's, where the catalog is too.
    public convenience init(folder: URL, method: String) throws { try self.init(folder: folder, method: method, writer: RowFile.pwriteAll) }

    init(folder: URL, method: String, writer: @escaping RowFile.Write) throws {
        let files = FileManager.default
        let name = "fingerprints-\(method)"
        // Those of another method can't be used.
        for old in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where old.hasPrefix("fingerprints-") && old != name {
            try? files.removeItem(at: folder.appending(path: old))
        }
        self.method = method
        self.folder = folder.appending(path: name)
        self.writer = writer
        do {
            db = try Self.open(self.folder)
        } catch {
            try? files.removeItem(at: self.folder)
            db = try Self.open(self.folder)
        }
        try db.write { try Self.removeUnknownFiles($0, self.folder) }
    }

    private static let database = "fingerprints.sqlite"

    private static func open(_ folder: URL) throws -> DatabasePool {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.qos = .utility
        let db = try DatabasePool(path: folder.appending(path: database).path, configuration: configuration)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("tables") { db in
            try db.create(table: "print", options: .withoutRowID) { t in
                t.column("cardID", .text).notNull()
                t.column("place", .integer).notNull()
                t.column("row", .integer).notNull()
                t.primaryKey(["cardID", "place"])
            }
            try db.create(table: "file") { t in
                t.primaryKey("language", .text)
                t.column("name", .text).notNull()
                t.column("rows", .integer).notNull()
            }
            try FeedPosition.create(db)
        }
        try migrator.migrate(db)
        // A file that is shorter than what was saved in it would take the scanner beyond its end.
        for row in try db.read({ try Row.fetchAll($0, sql: "SELECT name, rows FROM file") }) {
            let name: String = row["name"], rows: Int = row["rows"]
            let size = try folder.appending(path: name).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size >= rows * bytes else { throw CocoaError(.fileReadCorruptFile) }
        }
        return db
    }

    /// What a save or a tidying up that was cut off has left.
    private static func removeUnknownFiles(_ db: Database, _ folder: URL) throws {
        let known = try Set(String.fetchAll(db, sql: "SELECT name FROM file"))
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !known.contains(name) && !name.hasPrefix(database) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    public func close() { try? db.close() }

    // MARK: What there is

    /// The server has no fingerprints of this method, as far as it has said. Those on the phone are kept.
    public var serverHasNone: Bool { none.withLock { !$0.isEmpty } }

    /// Whether the cards and fingerprints of a language have all come once. Only then can it be scanned: without one of two cards that
    /// look alike, the other would be taken for it.
    public func isComplete(_ language: String, catalog: Catalog) -> Bool {
        catalog.isComplete(.cards, language: language) && (try? db.read { try FeedPosition.read($0, Self.position(language)).complete }) == true
    }

    /// Cheap enough to ask after each page.
    public func progress(of language: String, catalog: Catalog) -> FingerprintProgress {
        let ids = CardLanguage.ids(of: language)
        func count(_ db: any DatabaseReader, _ sql: String) -> Int {
            (try? db.read { try Int.fetchOne($0.cachedStatement(sql: sql), arguments: [ids.from, ids.below]) }) ?? 0
        }
        let expected = count(catalog.db, "SELECT COUNT(*) FROM card WHERE id >= ? AND id < ? AND large IS NOT NULL")
        // Fingerprints can come for cards that the app doesn't have.
        let come = count(db, "SELECT COUNT(*) FROM print WHERE cardID >= ? AND cardID < ? AND place = 0")
        return FingerprintProgress(come: min(come, expected), expected: expected)
    }

    /// What the fingerprints take on the phone.
    public func size() async throws -> FolderSize { try await FolderSize.of([folder]) }

    // MARK: Saving

    private static func position(_ language: String) -> String { "fingerprints-\(language)" }

    func cursor(of language: String) async throws -> String? { try await db.read { try FeedPosition.read($0, Self.position(language)).cursor } }
    func startOver(_ language: String) async throws { try await db.write { try FeedPosition.startOver($0, Self.position(language)) } }
    func missing(_ language: String) { _ = none.withLock { $0.insert(language) } }

    /// Saves the page's fingerprints and its cursor, or nothing. Whether anything became different.
    func save(_ page: FingerprintFeed.Page, of language: String) async throws -> Bool {
        _ = none.withLock { $0.remove(language) }
        guard page.cards.allSatisfy({ $0.card.hasPrefix("\(language)/") && $0.fingerprints.allSatisfy { $0.count == Self.bytes } })
        else { throw ServerError.unreadable }
        let different = try await db.write { [folder, writer] db in
            let saved = try Row.fetchOne(db, sql: "SELECT name, rows FROM file WHERE language = ?", arguments: [language])
            // A language that the server has none of gets no file.
            guard saved != nil || !page.cards.isEmpty else {
                var different = false
                try FeedPosition.advance(db, Self.position(language), cursor: page.cursor, more: page.more) { _ in different = true }
                return different
            }
            let name: String = saved?["name"] ?? "\(language).prints"
            var rows: Int = saved?["rows"] ?? 0
            // What a cut-off save has left after the last saved row is written over.
            let file = try RowFile(folder.appending(path: name), writer: writer)
            var different = false
            for card in page.cards {
                let before = try Int.fetchAll(db.cachedStatement(sql: "SELECT row FROM print WHERE cardID = ? ORDER BY place"), arguments: [card.card])
                // The same again, as after a "start over", takes no new room.
                if before.count == card.fingerprints.count, try zip(before, card.fingerprints).allSatisfy({ try file.read($0) == $1 }) { continue }
                different = true
                try db.cachedStatement(sql: "DELETE FROM print WHERE cardID = ?").execute(arguments: [card.card])
                for (place, fingerprint) in card.fingerprints.enumerated() {
                    try file.write(fingerprint, at: rows)
                    try db.cachedStatement(sql: "INSERT INTO print (cardID, place, row) VALUES (?, ?, ?)").execute(arguments: [card.card, place, rows])
                    rows += 1
                }
            }
            try file.sync()
            try db.execute(sql: "INSERT OR REPLACE INTO file (language, name, rows) VALUES (?, ?, ?)", arguments: [language, name, rows])
            // Nothing is removed when all has come again: a server that was put back may lack some for a while.
            try FeedPosition.advance(db, Self.position(language), cursor: page.cursor, more: page.more) { _ in different = true }
            return different
        }
        if !page.more { await tidy(language) }
        return different
    }

    /// Makes a new file without the rows that are nobody's, when that is much of it. Without room for it the old one stays.
    private func tidy(_ language: String) async {
        do {
            let old: String? = try await db.write { [folder, writer] db in
                guard let saved = try Row.fetchOne(db, sql: "SELECT name, rows FROM file WHERE language = ?", arguments: [language]) else { return nil }
                let name: String = saved["name"], rows: Int = saved["rows"]
                let ids = CardLanguage.ids(of: language)
                let live = try Row.fetchAll(db, sql: "SELECT cardID, place, row FROM print WHERE cardID >= ? AND cardID < ? ORDER BY cardID, place",
                                            arguments: [ids.from, ids.below])
                let dead = rows - live.count
                guard dead >= 1000, dead * 4 > rows else { return nil }
                let other = name == "\(language).prints" ? "\(language)-2.prints" : "\(language).prints"
                // Whoever has a file of this name mapped keeps it: a new one is made.
                try? FileManager.default.removeItem(at: folder.appending(path: other))
                let from = try RowFile(folder.appending(path: name), writer: writer)
                let to = try RowFile(folder.appending(path: other), writer: writer)
                let update = try db.makeStatement(sql: "UPDATE print SET row = ? WHERE cardID = ? AND place = ?")
                var buffer = Data()
                for (new, row) in live.enumerated() {
                    buffer += try from.read(row["row"])
                    if buffer.count >= 256 * Self.bytes || new == live.count - 1 {
                        try to.write(buffer, at: new + 1 - buffer.count / Self.bytes)
                        buffer.removeAll(keepingCapacity: true)
                    }
                    try update.execute(arguments: [new, row["cardID"] as String, row["place"] as Int])
                }
                try to.sync()
                try db.execute(sql: "UPDATE file SET name = ?, rows = ? WHERE language = ?", arguments: [other, live.count, language])
                return name
            }
            if let old { try FileManager.default.removeItem(at: folder.appending(path: old)) }
        } catch {
            // The page is saved; only the room isn't given back.
            try? await db.write { [folder] in try Self.removeUnknownFiles($0, folder) }
        }
    }
}
