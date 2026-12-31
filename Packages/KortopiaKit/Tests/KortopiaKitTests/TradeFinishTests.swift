import Foundation
import GRDB
import Testing
import os
@testable import KortopiaKit

private let day: Int64 = 86_400_000
private let later = Date(milliseconds: 100 * day)

/// Every row of every table, with its rowid: to see that nothing at all has changed.
private func dump(_ database: PortfolioDatabase, _ only: String? = nil) throws -> [String] {
    try database.db.read { db in
        try Row.fetchAll(db, sql: "SELECT name, sql FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").flatMap { table -> [String] in
            let name: String = table["name"], sql: String = table["sql"]
            guard only == nil || only == name else { return [] }
            let columns = sql.contains("WITHOUT ROWID") ? "*" : "rowid, *"
            return try Row.fetchAll(db, sql: "SELECT \(columns) FROM \(name.quotedDatabaseIdentifier)").map { row in
                "\(name) " + row.map { "\($0)=\($1)" }.joined(separator: " ")
            }
        }.sorted()
    }
}

private struct Kept: Equatable {
    var version, condition: String
    var addedAt: Int64
}

private extension Phone {
    var kept: [String: Kept] {
        get throws {
            Dictionary(uniqueKeysWithValues: try portfolio.entries().flatMap { entry in
                entry.copies.map { ($0.id, Kept(version: entry.version, condition: $0.condition, addedAt: $0.addedAt.milliseconds)) }
            })
        }
    }
}

/// Four copies of two cards, one of which goes out from each card, and two cards that come in.
private struct Table {
    let phone: Phone
    /// Two alike, one of which is traded, another version of the same card, and another card.
    let spare, out, other, second: String
    let cards: [TradeCard]
    let taking: [ShownCopy]
    var portfolio: PortfolioDatabase { phone.portfolio }
    var added: [String] { get throws { try phone.kept.keys.filter { ![spare, out, other, second].contains($0) } } }

    init(_ server: PretendServer, received: String = "reverse") throws {
        phone = try Phone(server)
        let portfolio = phone.portfolio
        func own(_ card: SavedCard, _ version: String, _ condition: String, at: Int64) throws -> String {
            let id = try portfolio.add(card, version: version, at: Date(milliseconds: at * day))[0]
            try portfolio.change([id], condition: condition)
            return id
        }
        spare = try own(card(), "normal", "good", at: 1)
        out = try own(card(), "normal", "good", at: 2)
        other = try own(card(), "reverse", "", at: 3)
        second = try own(card("sv01-002"), "normal", "played", at: 4)
        cards = [TradeCard(card: card("sv01-004"), side: .theirs, version: "normal", place: 4),
                 TradeCard(card: card("sv01-003"), side: .theirs, version: received, condition: "poor", place: 3),
                 TradeCard(card: card("sv01-002"), side: .ours, version: "normal", condition: "played", copy: second, place: 2),
                 TradeCard(card: card(), side: .ours, version: "normal", condition: "good", copy: out, place: 1)]
        taking = [ShownCopy(id: second, cardID: "en/sv01-002", version: "normal", condition: "played", grading: nil),
                  ShownCopy(id: out, cardID: "en/sv01-001", version: "normal", condition: "good", grading: nil)]
        try portfolio.saveTrade(cards)
    }

    @discardableResult
    func finish() throws -> FinishedTrade { try portfolio.finishTrade(cards, taking: taking, at: later) }

    func sync() async throws { try await phone.engine.sync(.portfolio) }
}

/// A change to the portfolio that a trade makes is all there or not at all, and it is never lost.
@Suite struct TradeFinishTests {
    let server = PretendServer()

    /// The server, this phone and another one have the same copies, and nothing waits.
    private func agree(_ table: Table, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await table.sync()
        let tablet = try Phone(server)
        try await tablet.engine.sync(.portfolio)
        let there = server.copies("mira").mapValues { Kept(version: $0.version, condition: $0.condition, addedAt: $0.addedAt) }
        #expect(try table.phone.kept == there, sourceLocation: sourceLocation)
        #expect(try tablet.kept == there, sourceLocation: sourceLocation)
        #expect(try table.portfolio.unsent() == 0, sourceLocation: sourceLocation)
    }

    private func queued(_ database: PortfolioDatabase) throws -> [Row] {
        try database.db.read { try Row.fetchAll($0, sql: "SELECT * FROM change ORDER BY place") }
    }

    private func column(_ name: String, _ rows: [Row]) -> [String?] { rows.map { $0[name] } }

    @Test func exactlyWhatWasShownGoesAndComes() async throws {
        let table = try Table(server)
        try await table.sync()
        let before = try table.phone.kept
        let trade = try table.finish()
        let kept = try table.phone.kept, added = try table.added
        #expect(Set(kept.keys) == Set([table.spare, table.other] + added) && added.count == 2)
        #expect(kept[table.spare] == before[table.spare] && kept[table.other] == before[table.other])
        let entries = try table.portfolio.entries()
        // The one at the top of their side is the newest.
        #expect(entries.prefix(2).map(\.card.id) == ["en/sv01-004", "en/sv01-003"])
        #expect(entries[0].version == "normal" && entries[0].copies.map(\.condition) == [""])
        #expect(entries[1].version == "reverse" && entries[1].copies.map(\.condition) == ["poor"])
        #expect(entries.prefix(2).allSatisfy { $0.addedAt == later })
        #expect(try table.portfolio.tradeCards().isEmpty)
        #expect(trade.cards == table.cards && Set(trade.removedCopies) == [table.out, table.second])
        #expect(trade.cardIDs == Set(table.cards.map(\.card.id)))

        let queue = try queued(table.portfolio)
        #expect(column("type", queue) == ["remove", "remove", "add", "add"])
        #expect(column("copy", queue) == [table.second, table.out, entries[1].copies[0].id, entries[0].copies[0].id])
        #expect(column("version", queue) == [nil, nil, "reverse", "normal"])
        #expect(column("condition", queue) == [nil, nil, "poor", nil])
        #expect(queue.map { $0["at"] as Int64 } == Array(repeating: later.milliseconds, count: 4))
        #expect((queue[2]["card"] as String?)?.contains("sv01-003") == true && queue[0]["card"] as String? == nil)
        #expect(try table.portfolio.unsent() == 4)
        try await agree(table)
        #expect(server.copies("mira").count == 4)
    }

    enum Stale: CaseIterable { case gone, condition, version, card, twice }

    @Test(arguments: Stale.allCases)
    func aCopyThatIsNotAsShownChangesNothing(_ stale: Stale) throws {
        let table = try Table(server)
        var taking = table.taking
        switch stale {
        case .gone: try table.portfolio.remove([table.out])
        case .condition: try table.portfolio.change([table.out], condition: "poor")
        case .version: try table.portfolio.change([table.out], to: "reverse")
        case .card: taking[1] = ShownCopy(id: table.out, cardID: "en/sv01-009", version: "normal", condition: "good", grading: nil)
        case .twice: taking.append(taking[0])
        }
        let before = try dump(table.portfolio)
        #expect(throws: PortfolioError.changed) { try table.portfolio.finishTrade(table.cards, taking: taking) }
        #expect(try dump(table.portfolio) == before)
    }

    /// The database fails in the middle of the work.
    private func breaking(_ table: Table, _ when: String) throws {
        try table.portfolio.db.write { try $0.execute(sql: "CREATE TRIGGER broken \(when) BEGIN SELECT RAISE(ABORT, 'broken'); END") }
    }

    @Test(arguments: ["BEFORE DELETE ON copy", "BEFORE INSERT ON change WHEN (SELECT COUNT(*) FROM change) > %d", "BEFORE INSERT ON copy",
                      "BEFORE DELETE ON tradeCard"])
    func aFailureInTheMiddleOfFinishingChangesNothing(_ when: String) throws {
        let table = try Table(server)
        try breaking(table, when.replacingOccurrences(of: "%d", with: "\(try queued(table.portfolio).count)"))
        let before = try dump(table.portfolio)
        #expect(throws: DatabaseError.self) { try table.finish() }
        #expect(try dump(table.portfolio) == before)
    }

    @Test(arguments: ["BEFORE DELETE ON copy", "BEFORE INSERT ON change WHEN (SELECT COUNT(*) FROM change) > %d", "BEFORE INSERT ON copy",
                      "BEFORE INSERT ON tradeCard"])
    func aFailureInTheMiddleOfUndoingChangesNothing(_ when: String) throws {
        let table = try Table(server)
        let trade = try table.finish()
        try breaking(table, when.replacingOccurrences(of: "%d", with: "\(try queued(table.portfolio).count)"))
        let before = try dump(table.portfolio)
        #expect(throws: DatabaseError.self) { try table.portfolio.undoTrade(trade) }
        #expect(try dump(table.portfolio) == before)
    }

    @Test func theAppClosesRightAfter() async throws {
        let phone = try Phone(server), url = temporaryDirectory().appending(path: "portfolio.sqlite")
        var database = try PortfolioDatabase(url: url, owner: "mira")
        func sync() async throws {
            try await SyncEngine(server: phone.connection, portfolio: database, catalog: phone.catalog) { _ in }.sync(.portfolio)
        }
        let id = try database.add(card(), version: "normal")[0]
        try await sync()
        let cards = [TradeCard(card: card("sv01-003"), side: .theirs, version: "reverse", place: 2),
                     TradeCard(card: card(), side: .ours, version: "normal", copy: id, place: 1)]
        try database.saveTrade(cards)
        _ = try database.finishTrade(cards, taking: [ShownCopy(id: id, cardID: "en/sv01-001", version: "normal", condition: "", grading: nil)])
        database.close()
        database = try PortfolioDatabase(url: url, owner: "mira")
        #expect(try database.tradeCards().isEmpty && database.entries().map(\.card.id) == ["en/sv01-003"])
        try await sync()
        #expect(server.copies("mira").values.map(\.card.id) == ["en/sv01-003"])
        #expect(try database.unsent() == 0)
    }

    @Test(arguments: [false, true])
    func offlineOrWithALostAnswerItIsSentOnce(_ lost: Bool) async throws {
        let table = try Table(server)
        try await table.sync()
        try table.finish()
        server.change { $0.trouble = [lost ? .loseAnswer : .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await table.sync() }
        #expect(try table.phone.kept.count == 4 && table.portfolio.unsent() == 4)
        try await agree(table)
        #expect(server.copies("mira").count == 4)
    }

    @Test func aReceivedCardThatTheServerRefusesIsKept() async throws {
        let table = try Table(server, received: "odd")
        try await table.sync()
        server.change { $0.refusedVersions = ["odd"] }
        try table.finish()
        try await table.sync()
        #expect(server.copies("mira").count == 3 && server.copies("mira")[table.out] == nil && server.copies("mira")[table.second] == nil)
        #expect(try table.phone.kept.values.filter { $0.version == "odd" }.count == 1)
        #expect(try table.phone.kept.count == 4 && table.portfolio.unsent() == 1)
    }

    @Test func aRemovalThatTheServerRefusesBringsNothingBack() async throws {
        let table = try Table(server)
        try await table.sync()
        try table.finish()
        server.change { $0.users["mira"]!.copies[table.out] = nil }
        try await table.sync()
        #expect(try table.phone.kept[table.out] == nil)
        try await agree(table)
        #expect(server.copies("mira").count == 4)
    }

    @Test func anotherDeviceHasRemovedTheSameCopy() async throws {
        let table = try Table(server)
        try await table.sync()
        server.edit("mira", { $0.removed = true }, copy: table.out)
        try table.finish()
        try await agree(table)
        #expect(server.copies("mira").count == 4)
    }

    // MARK: Undo

    /// The copies that went out are back as they were, and those that came in are gone.
    private func undone(_ table: Table, _ before: [String: Kept], sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await agree(table, sourceLocation: sourceLocation)
        #expect(try table.phone.kept == before, sourceLocation: sourceLocation)
        #expect(try table.portfolio.tradeCards() == table.cards, sourceLocation: sourceLocation)
    }

    @Test func undoneBeforeAnythingWasSentTheCopiesAreAsBefore() async throws {
        let table = try Table(server)
        try await table.sync()
        // One of them has never been sent.
        try await table.portfolio.db.write { try $0.execute(sql: "UPDATE copy SET onServer = 0 WHERE id = ?", arguments: [table.second]) }
        let rows = try dump(table.portfolio, "copy"), before = try table.phone.kept
        let trade = try table.finish()
        try table.portfolio.undoTrade(trade)
        #expect(try dump(table.portfolio, "copy") == rows)
        #expect(try table.portfolio.tradeCards() == table.cards)
        #expect(column("type", try queued(table.portfolio)) == ["remove", "remove", "add", "add", "remove", "remove", "restore", "restore"])
        try await undone(table, before)
    }

    @Test func undoneWhenTheCardsWereNeverSentAtAll() async throws {
        let table = try Table(server)
        let before = try table.phone.kept
        try table.portfolio.undoTrade(try table.finish())
        try await undone(table, before)
    }

    @Test func undoneAfterAllWasSent() async throws {
        let table = try Table(server)
        try await table.sync()
        let before = try table.phone.kept
        let trade = try table.finish()
        try await table.sync()
        try table.portfolio.undoTrade(trade)
        #expect(try table.portfolio.unsent() == 4)
        try await undone(table, before)
    }

    @Test func undoneWhileTheRemovalIsOnItsWay() async throws {
        let table = try Table(server), portfolio = table.portfolio
        try await table.sync()
        let before = try table.phone.kept
        let trade = try table.finish()
        server.change { $0.trouble = [.meanwhile { try portfolio.undoTrade(trade) }, .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await table.sync() }
        // The answer said that they are removed, but the "restore" waits.
        #expect(try table.phone.kept == before)
        try await undone(table, before)
    }

    @Test func finishedAndUndoneWhileSomethingElseIsOnItsWay() async throws {
        let table = try Table(server), portfolio = table.portfolio
        try await table.sync()
        // Another device has said something about the copy, and the answer with it comes while the trade is made.
        server.edit("mira", { $0.condition = "poor" }, copy: table.out)
        var before = try table.phone.kept
        before[table.out]!.condition = "poor"
        let cards = table.cards, taking = table.taking
        server.change { $0.trouble = [.meanwhile { try portfolio.undoTrade(try portfolio.finishTrade(cards, taking: taking)) }, .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await table.sync() }
        // Said about the copy while the removal and the "restore" both waited: it counts at once.
        #expect(try table.phone.kept == before)
        try await undone(table, before)
    }

    /// The other device's change is passed over while the copy is gone here, so the server has to tell it once more.
    @Test(arguments: [false, true])
    func theServersWordCountsForACopyThatComesBack(_ finishedDuringTheSync: Bool) async throws {
        let table = try Table(server), portfolio = table.portfolio
        try await table.sync()
        var before = try table.phone.kept
        before[table.out]!.condition = "poor"
        server.edit("mira", { $0.condition = "poor" }, copy: table.out)
        if finishedDuringTheSync {
            let cards = table.cards, taking = table.taking
            let trade = OSAllocatedUnfairLock<FinishedTrade?>(initialState: nil)
            server.change { $0.trouble = [.meanwhile { let done = try portfolio.finishTrade(cards, taking: taking); trade.withLock { $0 = done } }, .noAnswer] }
            await #expect(throws: ServerError.noAnswer) { try await table.sync() }
            try portfolio.undoTrade(try #require(trade.withLock { $0 }))
        } else {
            try portfolio.undoTrade(try table.finish())
        }
        try await undone(table, before)
    }

    @Test func undoneAfterALostAnswer() async throws {
        let table = try Table(server)
        try await table.sync()
        let before = try table.phone.kept
        let trade = try table.finish()
        server.change { $0.trouble = [.loseAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await table.sync() }
        try table.portfolio.undoTrade(trade)
        try await undone(table, before)
        #expect(server.copies("mira").count == 4)
    }

    @Test(arguments: [false, true], [false, true])
    func undoneAfterTheServerWasPutBack(hadTheCopy: Bool, syncedFirst: Bool) async throws {
        let empty = server.change { $0.users }
        let table = try Table(server)
        try await table.sync()
        let backup = hadTheCopy ? server.change { $0.users } : empty
        let before = try table.phone.kept
        let trade = try table.finish()
        try await table.sync()
        server.change { $0.users = backup; $0.epoch += 1 }
        if syncedFirst { try await table.sync() }
        try table.portfolio.undoTrade(trade)
        try await undone(table, before)
        #expect(server.copies("mira").count == 4)
    }

    @Test func undoneWhileAllIsFetchedAgainAfterTheCopyHasBeenPassed() async throws {
        let table = try Table(server), portfolio = table.portfolio
        try await table.sync()
        server.edit("mira", { $0.condition = "poor" }, copy: table.out)
        var before = try table.phone.kept
        before[table.out]!.condition = "poor"
        let trade = try table.finish()
        // The copy comes last but one, then comes the undo, and then the rest.
        server.change {
            $0.epoch += 1
            $0.pageSize = 1
            for (number, id) in [table.out, table.spare, table.other, table.second].enumerated() { $0.users["mira"]!.copies[id]!.rev = number + 1 }
            $0.users["mira"]!.rev = 4
            $0.trouble = [.slow(.zero), .slow(.zero), .meanwhile { try portfolio.undoTrade(trade) }]
        }
        try await table.sync()
        try await undone(table, before)
    }

    @Test func aRestoreThatIsRefusedComparesEverything() async throws {
        let table = try Table(server)
        try await table.sync()
        let before = try table.phone.kept
        let trade = try table.finish()
        try await table.sync()
        server.change { $0.users["mira"]!.copies[table.out] = nil }
        try table.portfolio.undoTrade(trade)
        try await undone(table, before)
        #expect(server.copies("mira")[table.out]?.condition == "good")
    }

    @Test func aCopyThatTheServerNeverTookIsStillHereAfterwards() async throws {
        let table = try Table(server)
        server.change { $0.refusedVersions = ["reverse"] }
        try await table.sync()
        let id = table.other, before = try table.phone.kept
        let cards = [TradeCard(card: card(), side: .ours, version: "reverse", copy: id, place: 1)]
        try table.portfolio.saveTrade(cards, removing: table.cards.map(\.id))
        let trade = try table.portfolio.finishTrade(cards, taking: [ShownCopy(id: id, cardID: "en/sv01-001", version: "reverse", condition: "", grading: nil)])
        try await table.sync()
        try table.portfolio.undoTrade(trade)
        try await table.sync()
        #expect(try table.phone.kept == before && table.portfolio.unsent() == 1)
    }

    @Test(arguments: [false, true])
    func aReceivedCopyChangedOrRemovedElsewhereIsTakenOutAllTheSame(_ removed: Bool) async throws {
        let table = try Table(server)
        try await table.sync()
        let before = try table.phone.kept
        let trade = try table.finish()
        try await table.sync()
        for id in try table.added {
            server.edit("mira", { if removed { $0.removed = true } else { $0.condition = "mint"; $0.version = "holo" } }, copy: id)
        }
        try await table.sync()
        #expect(try table.phone.kept.count == (removed ? 2 : 4))
        try table.portfolio.undoTrade(trade)
        try await undone(table, before)
    }

    @Test func anotherDeviceChangesTheConditionOfTheRemovedCopy() async throws {
        let table = try Table(server)
        try await table.sync()
        var before = try table.phone.kept
        before[table.out]!.condition = "mint"
        let trade = try table.finish()
        try await table.sync()
        server.edit("mira", { $0.condition = "mint" }, copy: table.out)
        try table.portfolio.undoTrade(trade)
        try await undone(table, before)
    }

    @Test func aCopyThatIsThereAlreadyIsLeftAlone() throws {
        let table = try Table(server)
        let trade = try table.finish()
        try table.portfolio.db.write { db in
            try PortfolioDatabase.save(db, PortfolioAnswer.Copy(id: table.out, card: card(), version: "holo", condition: "mint", addedAt: 5),
                                       onServer: true, round: 1)
        }
        try table.portfolio.undoTrade(trade)
        #expect(try table.phone.kept[table.out] == Kept(version: "holo", condition: "mint", addedAt: 5))
        #expect(try queued(table.portfolio).filter { $0["type"] == "restore" }.map { $0["copy"] as String } == [table.second])
    }

    @Test func aRowThatHasBeenTakenMeanwhileIsNotOverwritten() throws {
        let table = try Table(server)
        let trade = try table.finish()
        // A copy that stays gets the row that one of those that went out had.
        try table.portfolio.db.write { try $0.execute(sql: "UPDATE copy SET rowid = 2 WHERE id = ?", arguments: [table.spare]) }
        try table.portfolio.undoTrade(trade)
        let rows = try table.portfolio.db.read { try Row.fetchAll($0, sql: "SELECT rowid AS row, id FROM copy") }
        let row = Dictionary(uniqueKeysWithValues: rows.map { ($0["id"] as String, $0["row"] as Int64) })
        #expect(row.count == 4 && row[table.spare] == 2 && row[table.second] == 4)
        #expect(row[table.out] != nil && row[table.out] != 2)
    }

    @Test func aColumnThatComesLaterIsPutBackToo() throws {
        let table = try Table(server)
        try table.portfolio.db.write { db in
            try db.execute(sql: "ALTER TABLE copy ADD COLUMN sticker TEXT")
            try db.execute(sql: "UPDATE copy SET sticker = 'gold' WHERE id = ?", arguments: [table.out])
        }
        let rows = try dump(table.portfolio, "copy")
        try table.portfolio.undoTrade(try table.finish())
        #expect(try dump(table.portfolio, "copy") == rows)
    }

    @Test func notUndoneWhenThereIsANewTrade() throws {
        let table = try Table(server)
        let trade = try table.finish()
        try table.portfolio.saveTrade([TradeCard(card: card(), side: .theirs, version: "normal", place: 1)])
        let before = try dump(table.portfolio)
        #expect(throws: TradeError.started) { try table.portfolio.undoTrade(trade) }
        #expect(try dump(table.portfolio) == before)
    }

    /// Each bit: whether there is a sync after that step.
    @Test(arguments: 0..<16)
    func finishedAndUndoneTwice(_ syncs: Int) async throws {
        let table = try Table(server)
        try await table.sync()
        let before = try table.phone.kept
        var trade = try table.finish()
        if syncs & 1 != 0 { try await table.sync() }
        try table.portfolio.undoTrade(trade)
        if syncs & 2 != 0 { try await table.sync() }
        trade = try table.finish()
        #expect(try table.phone.kept.count == 4 && table.phone.kept[table.out] == nil)
        if syncs & 4 != 0 { try await table.sync() }
        try table.portfolio.undoTrade(trade)
        if syncs & 8 != 0 { try await table.sync() }
        try await undone(table, before)
    }
}
