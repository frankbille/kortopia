import Foundation
import GRDB
import Testing
@testable import KortopiaKit

/// What the portfolio keeps on the phone. The sync of it is in `PortfolioSyncTests`.
@Suite struct PortfolioTests {
    let database = try! PortfolioDatabase.inMemory()

    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + seconds) }
    private func queued(_ database: PortfolioDatabase) throws -> Int { try database.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM change")! } }

    @Test func copiesAreGroupedByCardAndVersion() throws {
        let first = try database.add(card(), version: "normal", at: at(1))
        let more = try database.add(card(), version: "normal", count: 2, at: at(2))
        try database.add(card(), version: "reverse", at: at(3))
        try database.add(card("sv01-002"), version: "normal", at: at(4))
        let entries = try database.entries()
        #expect(entries.map(\.id) == [.init(cardID: "en/sv01-002", version: "normal"), .init(cardID: "en/sv01-001", version: "reverse"),
                                      .init(cardID: "en/sv01-001", version: "normal")])
        #expect(entries[2].quantity == 3 && entries[2].addedAt == at(1))
        #expect(entries[2].copies.map(\.id) == [more[1], more[0], first[0]])
    }

    @Test func anotherCopyDoesNotMoveACard() throws {
        try database.add(card(), version: "normal", at: at(1))
        try database.add(card("sv01-002"), version: "normal", at: at(2))
        try database.add(card(), version: "normal", at: at(3))
        #expect(try database.entries().map(\.card.id) == ["en/sv01-002", "en/sv01-001"])
    }

    @Test func cardsOfTheSameMillisecondKeepTheirOrder() throws {
        let refs = (1...9).map { "sv01-00\($0)" }
        for ref in refs { try database.add(card(ref), version: "normal", at: at(1)) }
        #expect(try database.entries().map(\.card.id) == refs.reversed().map { "en/\($0)" })
    }

    @Test func copiesAreRemovedAndChangedByTheirIds() throws {
        let ids = try database.add(card(), version: "normal", count: 3)
        try database.remove([ids[0]])
        try database.change([ids[1]], to: "reverse")
        #expect(try database.entries().map { [$0.version] + $0.copies.map(\.id) }.sorted { $0[0] < $1[0] } == [["normal", ids[2]], ["reverse", ids[1]]])
        #expect(try queued(database) == 5)
    }

    @Test func whatIsGoneOrAlreadySoIsLeftOut() throws {
        let ids = try database.add(card(), version: "normal", count: 2)
        try database.remove([ids[0]])
        try database.remove([ids[0], "no-such-copy"])
        try database.change([ids[0], "no-such-copy"], to: "reverse")
        try database.change([ids[1]], to: "normal")
        #expect(try queued(database) == 3)
        #expect(try database.entries().map(\.quantity) == [1])
    }

    private func conditions(_ database: PortfolioDatabase) throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try database.entries().flatMap(\.copies).map { ($0.id, $0.condition) })
    }

    @Test func conditionsArePerCopy() throws {
        let ids = try database.add(card(), version: "normal", count: 3)
        try database.change([ids[0]], condition: "near-mint")
        try database.change([ids[2]], condition: "played")
        #expect(try conditions(database) == [ids[0]: "near-mint", ids[1]: "", ids[2]: "played"])
        #expect(try database.entries().map(\.quantity) == [3])
    }

    @Test func aConditionThatIsGoneOrAlreadySoIsLeftOut() throws {
        let ids = try database.add(card(), version: "normal", count: 2)
        try database.remove([ids[0]])
        try database.change([ids[0], "no-such-copy", ids[1]], condition: "")
        #expect(try queued(database) == 3)
        try database.change([ids[1]], condition: "good")
        try database.change([ids[1]], condition: "good")
        #expect(try queued(database) == 4)
    }

    @Test func removingAConditionIsQueuedToo() async throws {
        let ids = try database.add(card(), version: "normal")
        try database.pretendSent() // nothing is sent before the portfolio has come once
        try database.change(ids, condition: "good")
        try database.change(ids, condition: "")
        #expect(try conditions(database) == [ids[0]: ""])
        let changes = try await database.nextRequest().changes
        #expect(changes.map(\.condition) == ["good", ""])
        #expect(changes.map(\.version) == [nil, nil])
    }

    @Test func aVersionChangeKeepsTheCondition() throws {
        let ids = try database.add(card(), version: "normal")
        try database.change(ids, condition: "excellent")
        try database.change(ids, to: "reverse")
        #expect(try conditions(database) == [ids[0]: "excellent"])
    }

    @Test func entriesOfSomeCards() throws {
        try database.add(card(), version: "normal", at: at(1))
        try database.add(card("sv01-002"), version: "normal", at: at(2))
        try database.add(card(), version: "reverse", at: at(3))
        try database.add(card("sv01-003"), version: "normal", at: at(4))
        #expect(try database.entries(of: ["en/sv01-001", "en/sv01-002", "en/none"]).map(\.version) == ["reverse", "normal", "normal"])
        #expect(try database.entries(of: []).isEmpty)
    }

    @Test func theCardIsShownAsSavedWithTheNewestCopy() throws {
        var renamed = card()
        renamed.name = "Forretress"
        try database.add(renamed, version: "normal", at: at(2))
        try database.add(card(), version: "normal", at: at(1))
        #expect(try database.entries().map(\.card) == [renamed])
        try database.add(card(), version: "normal", at: at(2)) // the same moment: the later one
        #expect(try database.entries().map(\.card) == [card()])
    }

    @Test(arguments: [false, true]) func aFailedWriteLeavesNeitherTheCopyNorAPlaceInTheQueue(changing: Bool) throws {
        let ids = try changing ? database.add(card(), version: "normal", count: 2) : []
        try database.db.write { try $0.execute(sql: "CREATE TRIGGER full BEFORE INSERT ON change BEGIN SELECT RAISE(ABORT, 'full'); END") }
        let before = try database.entries(), waiting = try queued(database)
        if changing {
            #expect(throws: DatabaseError.self) { try database.remove(ids) }
            #expect(throws: DatabaseError.self) { try database.change(ids, to: "reverse") }
            #expect(throws: DatabaseError.self) { try database.change(ids, condition: "good") }
        } else {
            #expect(throws: DatabaseError.self) { try database.add(card(), version: "normal", count: 2) }
        }
        #expect(try database.entries() == before)
        #expect(try queued(database) == waiting)
    }

    // MARK: The file

    let url = temporaryDirectory().appending(path: "portfolio.sqlite")

    /// A portfolio in a file, everything in the file itself.
    private func made(_ prepare: (Database) throws -> Void = { _ in }) throws {
        let database = try PortfolioDatabase(url: url, owner: "mira")
        try database.add(card(), version: "normal", count: 200)
        try database.db.writeWithoutTransaction { db in
            try prepare(db)
            try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
        }
        database.close()
    }

    private func refuses(_ owner: String = "mira", _ expected: (any Error) -> Bool) throws {
        let before = try Data(contentsOf: url)
        #expect { try PortfolioDatabase(url: url, owner: owner) } throws: { expected($0) }
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func isThereAfterReopening() throws {
        let first = try PortfolioDatabase(url: url, owner: "mira")
        let ids = try first.add(card(), version: "normal", count: 2)
        try first.remove([ids[0]])
        let entries = try first.entries()
        first.close()
        let again = try PortfolioDatabase(url: url, owner: "mira")
        #expect(try again.entries() == entries)
        #expect(try again.unsent() == 2)
    }

    @Test func isInBackups() throws {
        try made()
        #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)
    }

    @Test func refusesANewerDatabaseAndLeavesIt() throws {
        try made { try $0.execute(sql: "INSERT INTO grdb_migrations VALUES ('v99')") }
        try refuses { $0 as? PortfolioError == .newerVersion }
    }

    @Test func refusesAnotherUsersDatabaseAndLeavesIt() throws {
        try made()
        try refuses("theo") { $0 as? PortfolioError == .anotherUser }
    }

    @Test func refusesAFileThatIsNoDatabaseAndLeavesIt() throws {
        try Data(String(repeating: "not a database ", count: 500).utf8).write(to: url)
        try refuses { $0 is DatabaseError }
    }

    @Test func refusesADamagedDatabaseAndLeavesIt() throws {
        try made()
        var bytes = try Data(contentsOf: url)
        bytes[39] &+= 7 // the header's count of free pages
        try bytes.write(to: url)
        try refuses { $0 as? PortfolioError == .damaged }
    }

    @Test func opensAVersion1Database() async throws {
        try fixture("v1.sqlite").write(to: url)
        try Data().write(to: URL(filePath: url.path + "-wal")) // as the app leaves it; see the next test
        let database = try PortfolioDatabase(url: url, owner: "mira")
        let entries = try database.entries()
        #expect(entries.map(\.version) == ["reverse", "holo", "normal"])
        #expect(entries.map(\.quantity) == [1, 1, 2])
        #expect(entries.map(\.card.id) == ["en/sv01-003", "en/sv01-002", "en/sv01-001"])
        #expect(entries[2].card == card())
        #expect(try database.isComplete())
        #expect(try database.unsent() == 3)
        let request = try await database.nextRequest()
        #expect(request.cursor == "1.1.~")
        #expect(request.changes.map(\.type) == [.add, .change, .remove])
    }

    @Test func aVersion1DatabaseHasNoConditionsAndCanGetThem() throws {
        try fixture("v1.sqlite").write(to: url)
        let database = try PortfolioDatabase(url: url, owner: "mira")
        let copies = try database.entries().flatMap(\.copies)
        #expect(copies.map(\.condition) == ["", "", "", ""])
        try database.change([copies[0].id], condition: "poor")
        #expect(try database.entries().flatMap(\.copies).map(\.condition) == ["poor", "", "", ""])
        #expect(try database.entries().map(\.quantity) == [1, 1, 2])
    }

    /// The look before opening is read-only, and SQLite can't open a database in WAL mode that way when there is no "-wal" file.
    @Test func opensADatabaseThatIsOnlyTheOneFile() throws {
        try fixture("v1.sqlite").write(to: url)
        try PortfolioDatabase(url: url, owner: "mira").close()
    }
}

/// Changes to copies as they were shown.
struct ShownCopies {
    private func shown(_ id: String, version: String = "normal", condition: String = "") -> ShownCopy {
        ShownCopy(id: id, cardID: "en/sv01-001", version: version, condition: condition, grading: nil)
    }

    /// Three copies, sent: the queue is empty.
    private func three(_ database: PortfolioDatabase) throws -> [String] {
        let ids = try database.add(card(), version: "normal", count: 3)
        try database.pretendSent()
        return ids
    }

    private func copies(_ database: PortfolioDatabase) throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try database.entries().flatMap { entry in entry.copies.map { ($0.id, "\(entry.version) \($0.condition)") } })
    }

    private func queue(_ database: PortfolioDatabase) throws -> [String] {
        try database.db.read { try String.fetchAll($0, sql: "SELECT type || ' ' || copy FROM change ORDER BY place") }
    }

    @Test func aCopyIsAddedWithItsCondition() throws {
        let database = try PortfolioDatabase.inMemory()
        try database.add(card(), version: "normal", condition: "good")
        try database.add(card(), version: "normal")
        #expect(try database.entries()[0].copies.map(\.condition) == ["", "good"])
        let queued = try database.db.read { try Optional<String>.fetchAll($0, sql: "SELECT condition FROM change ORDER BY place") }
        #expect(queued == ["good", nil])
    }

    @Test func allAreChangedAndQueued() throws {
        let database = try PortfolioDatabase.inMemory(), ids = try three(database)
        try database.change(ids.map { shown($0) }, .condition("mint"))
        #expect(try Set(copies(database).values) == ["normal mint"])
        #expect(try queue(database) == ids.map { "change \($0)" })
        try database.change(ids.map { shown($0, condition: "mint") }, .remove)
        #expect(try copies(database).isEmpty)
    }

    @Test func whatChangesNothingQueuesNothing() throws {
        let database = try PortfolioDatabase.inMemory(), ids = try three(database)
        try database.change(ids.map { shown($0) }, .version("normal"))
        try database.change([shown(ids[0])], .condition(""))
        #expect(try queue(database).isEmpty)
    }

    @Test(arguments: [ShownCopy(id: "gone", cardID: "en/sv01-001", version: "normal", condition: "", grading: nil),
                      ShownCopy(id: "", cardID: "en/sv01-002", version: "normal", condition: "", grading: nil),
                      ShownCopy(id: "", cardID: "en/sv01-001", version: "reverse", condition: "", grading: nil),
                      ShownCopy(id: "", cardID: "en/sv01-001", version: "normal", condition: "good", grading: nil),
                      ShownCopy(id: "twice", cardID: "en/sv01-001", version: "normal", condition: "", grading: nil)])
    func oneThatIsNotAsShownStopsAll(other: ShownCopy) throws {
        let database = try PortfolioDatabase.inMemory(), ids = try three(database), before = try copies(database)
        // "" stands for the third copy, "twice" for the first once more.
        let last = other.id == "gone" ? other
            : ShownCopy(id: other.id == "" ? ids[2] : ids[0], cardID: other.cardID, version: other.version, condition: other.condition, grading: nil)
        #expect(throws: PortfolioError.changed) { try database.change([shown(ids[0]), shown(ids[1]), last], .remove) }
        #expect(try copies(database) == before && queue(database).isEmpty)
    }

    @Test func aWriteThatFailsChangesNoCopyAndQueuesNothing() throws {
        let database = try PortfolioDatabase.inMemory(), ids = try three(database), before = try copies(database)
        try database.db.write {
            try $0.execute(sql: "CREATE TRIGGER no BEFORE INSERT ON change WHEN (SELECT COUNT(*) FROM change) = 2 BEGIN SELECT RAISE(ABORT, 'no'); END")
        }
        #expect(throws: (any Error).self) { try database.change(ids.map { shown($0) }, .version("reverse")) }
        #expect(try copies(database) == before && queue(database).isEmpty)
    }

    @Test func allCopiesAndTheirChangesAreThereWhenItIsOpenedAgain() throws {
        let url = temporaryDirectory().appending(path: "p.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let database = try PortfolioDatabase(url: url, owner: "me"), ids = try three(database)
        try database.change(ids.map { shown($0) }, .version("reverse"))
        database.close()
        let again = try PortfolioDatabase(url: url, owner: "me")
        #expect(try Set(copies(again).values) == ["reverse "] && queue(again) == ids.map { "change \($0)" })
    }
}
