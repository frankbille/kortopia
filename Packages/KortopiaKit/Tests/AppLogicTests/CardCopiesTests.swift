import CardScanner
import Foundation
import GRDB
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let pineco = card(versions: ["normal", "reverse", "holo"])
private let saved = SavedCard(pineco)

private final class Clock {
    var time = Date(timeIntervalSince1970: 0)
}

private func copies(_ owned: Portfolio) -> [String: String] {
    Dictionary(uniqueKeysWithValues: owned.entries.flatMap { entry in entry.copies.map { ($0.id, "\(entry.version) \($0.condition)") } })
}

private func text(_ page: CardCopies) -> [String] { page.lines.map { "\($0.count) \($0.version) \($0.condition)" } }

/// As a sync does when another device has removed them.
private func removeElsewhere(_ ids: [String], from database: PortfolioDatabase) async throws {
    let answer = PortfolioAnswer(cursor: "1", more: false, refused: [], copies: [], removed: ids)
    _ = try await database.save(answer, to: database.nextRequest())
}

private struct Rig {
    let database: PortfolioDatabase, owned: Portfolio, page: CardCopies, clock = Clock()

    /// Copies of the normal version, not heard of by the server.
    init(_ count: Int = 3, database: PortfolioDatabase? = nil) throws {
        let database = try database ?? .inMemory()
        try database.add(saved, version: "normal", count: count)
        self.database = database
        owned = portfolio(database)
        let clock = clock
        page = CardCopies(portfolio: owned, card: saved, opened: "normal") { clock.time }
    }

    var line: CopyLine { page.lines[0] }
}

struct CardPage {
    @Test func oneOfSeveralIsTheNewestAndTheOthersStay() throws {
        let rig = try Rig(), ids = rig.line.copies.map(\.id)
        #expect(rig.page.change(rig.line, .one, .version("reverse")))
        #expect(copies(rig.owned) == [ids[0]: "reverse ", ids[1]: "normal ", ids[2]: "normal "])
        #expect(text(rig.page) == ["2 normal ", "1 reverse "])
    }

    @Test func allChangesAll() throws {
        let rig = try Rig()
        #expect(rig.page.change(rig.line, .all, .condition("good")))
        #expect(text(rig.page) == ["3 normal good"] && !rig.page.changedElsewhere)
    }

    @Test func allCopiesOfTheCardInOneGo() throws {
        let rig = try Rig()
        #expect(rig.page.change(rig.line, .one, .condition("played")) && rig.page.add(version: "holo"))
        let lines = rig.page.lines
        #expect(rig.page.change(lines, .condition("good")))
        #expect(text(rig.page) == ["3 normal good", "1 holo good"])
        // As they were shown, or none of them.
        #expect(!rig.page.change(lines, .version("reverse")))
        #expect(rig.page.changedElsewhere && text(rig.page) == ["3 normal good", "1 holo good"])
        #expect(rig.page.change(rig.page.lines, .version("reverse")))
        #expect(text(rig.page) == ["4 reverse good"])
    }

    @Test func addingOneLikeALineAndOneInAVersion() throws {
        let rig = try Rig(1)
        #expect(rig.page.change(rig.line, .all, .condition("played")))
        #expect(rig.page.addOne(to: rig.line))
        #expect(rig.page.add(version: "holo"))
        #expect(text(rig.page) == ["2 normal played", "1 holo "])
        #expect(try rig.database.entries() == rig.owned.entries)
    }

    @Test func theOpenedVersionIsFirst() throws {
        let rig = try Rig(1)
        #expect(rig.page.add(version: "holo"))
        #expect(CardCopies(portfolio: rig.owned, card: saved, opened: "holo").lines.map(\.version) == ["holo", "normal"])
        #expect(rig.page.versions == ["normal", "reverse", "holo"] && rig.page.names["holo"] == "Holo")
    }

    @Test(arguments: [false, true])
    func aCopyRemovedElsewhereStopsTheChange(oneOfThem: Bool) async throws {
        let rig = try Rig(), line = rig.line, ids = line.copies.map(\.id)
        try await removeElsewhere(oneOfThem ? [ids[0]] : ids, from: rig.database)
        #expect(!rig.page.change(line, .all, .version("reverse")))
        #expect(rig.page.changedElsewhere && !rig.owned.saveFailed)
        #expect(text(rig.page) == (oneOfThem ? ["2 normal "] : []))
        #expect(try rig.database.entries() == rig.owned.entries)
        rig.page.noted()
        #expect(!rig.page.changedElsewhere)
        // One of them is a certain one, the newest. It is gone, and no other one is taken for it.
        #expect(!rig.page.change(line, .one, .condition("good")))
        #expect(rig.page.changedElsewhere && text(rig.page) == (oneOfThem ? ["2 normal "] : []))
    }

    @Test func aVersionChangedElsewhereStopsTheChange() throws {
        let rig = try Rig(1), line = rig.line
        try rig.database.change([line.copies[0].id], to: "holo")
        #expect(!rig.page.remove([line]))
        #expect(rig.page.changedElsewhere && text(rig.page) == ["1 holo "])
        #expect(rig.page.remove(rig.page.lines))
        #expect(!rig.page.changedElsewhere && rig.page.lines.isEmpty)
    }

    @Test func thePageKeepsItsCardWhenNoCopyIsLeft() async throws {
        let rig = try Rig(), line = rig.line
        try await removeElsewhere(line.copies.map(\.id), from: rig.database)
        await rig.owned.reload()
        #expect(rig.page.lines.isEmpty && rig.page.card == saved)
        #expect(!rig.page.change(line, .one, .condition("good")))
        #expect(!rig.page.remove([line]))
        #expect(rig.page.changedElsewhere)
        #expect(rig.page.add(version: "normal"))
        #expect(!rig.page.changedElsewhere && text(rig.page) == ["1 normal "])
    }

    @Test func aFailedWriteChangesNoCopyAndNothingInTheQueue() throws {
        let rig = try Rig(), before = copies(rig.owned)
        try rig.database.db.write {
            try $0.execute(sql: "CREATE TRIGGER no BEFORE INSERT ON change WHEN (SELECT COUNT(*) FROM change) = 5 BEGIN SELECT RAISE(ABORT, 'no'); END")
        }
        #expect(!rig.page.change(rig.line, .all, .version("reverse")))
        #expect(rig.owned.saveFailed && !rig.page.changedElsewhere)
        #expect(copies(rig.owned) == before)
        #expect(try rig.database.entries() == rig.owned.entries)
        #expect(try rig.database.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM change") } == 3)
    }

    @Test func tapsOnTheCountWaitAfterAnotherDeviceChangedTheLines() async throws {
        let rig = try Rig(), before = rig.page.lines
        // Another device has added one.
        try rig.database.add(saved, version: "normal")
        await rig.owned.reload()
        rig.page.changed(before, rig.page.lines)
        #expect(!rig.page.addOne(to: rig.line) && !rig.page.removeOne(from: rig.line))
        #expect(rig.line.count == 4)
        // Neither does a choice in an open menu, and that is said.
        #expect(!rig.page.changedElsewhere && !rig.page.change(rig.line, .all, .condition("good")))
        #expect(rig.page.changedElsewhere && text(rig.page) == ["4 normal "])
        // A question is about the lines it was asked with.
        #expect(rig.page.add(version: "holo"))
        #expect(rig.page.remove([rig.page.lines[1]]))
        rig.clock.time += ScanModel.pause
        #expect(rig.page.change(rig.line, .one, .condition("good")))
        #expect(!rig.page.changedElsewhere)
        #expect(rig.page.addOne(to: rig.line))
        #expect(rig.page.removeOne(from: rig.page.lines[0]))
    }

    @Test func whatIsDoneHereMakesNoTapWaitUnlessTheLinesMove() throws {
        let rig = try Rig()
        for _ in 0..<3 {
            let before = rig.page.lines
            #expect(rig.page.addOne(to: rig.line))
            rig.page.changed(before, rig.page.lines)
        }
        #expect(rig.line.count == 6)
        let before = rig.page.lines
        #expect(rig.page.change(rig.line, .one, .condition("mint")))
        rig.page.changed(before, rig.page.lines)
        #expect(!rig.page.addOne(to: rig.line))
    }

    @Test func theLastCopyOfALineIsNotTakenByMinus() throws {
        let rig = try Rig(2), line = rig.line
        #expect(rig.page.removeOne(from: line))
        // Also when the screen hasn't been drawn again, and the second tap is about the line as it was.
        #expect(!rig.page.removeOne(from: rig.line) && !rig.page.removeOne(from: line))
        #expect(rig.line.count == 1 && !rig.page.changedElsewhere)
    }

    @Test func quickTapsOnMinusTakeOneEach() throws {
        let rig = try Rig(), line = rig.line
        #expect(rig.page.removeOne(from: line) && rig.page.removeOne(from: line))
        #expect(rig.line.copies == [line.copies[2]])
    }
}

struct UndoAfterThePage {
    @Test func theScannedCopyGoesAlthoughAnotherOneLikeItWasChanged() throws {
        let owned = portfolio(), scan = UUID()
        owned.add(pineco, version: "normal", scan: scan)
        owned.add(pineco, version: "normal")
        let scanned = owned.additions[0].copy
        #expect(owned.change(owned.lines(of: saved.id)[0], .one, .version("reverse")) == .done)
        #expect(owned.undo(scan: scan, version: "normal"))
        #expect(copies(owned)[scanned] == nil && Array(copies(owned).values) == ["reverse "])
    }

    @Test func theScannedCopyGoesAlsoAfterItsVersionWasChanged() throws {
        let owned = portfolio(), scan = UUID()
        owned.add(pineco, version: "normal")
        owned.add(pineco, version: "normal", scan: scan)
        let scanned = owned.additions[0].copy
        #expect(owned.change(owned.lines(of: saved.id)[0], .one, .version("reverse")) == .done)
        #expect(owned.added(from: scan) == ["reverse": 1])
        #expect(owned.undo(scan: scan, version: "reverse"))
        #expect(copies(owned)[scanned] == nil && Array(copies(owned).values) == ["normal "])
    }
}
