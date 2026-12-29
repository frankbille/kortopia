import CardScanner
import Foundation
import GRDB
import KortopiaKit
import Testing
@testable import AppLogic

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee")

private func accept(_ card: Card) -> ScanUpdate {
    ScanUpdate(event: .accept(card, how: .number), present: true)
}

private extension ScanModel {
    var result: ScanResult? { if case .found(let result) = state { result } else { nil } }
    /// What the list shows: each row's card with its versions and the copies added of them.
    var rows: [String] {
        recent.map { scan in ([scan.card.name] + lines(scan).map { "\($0.version) \($0.added)" }).joined(separator: ", ") }
    }
}

struct ScannedMarks {
    private let owned = portfolio()
    private let model: ScanModel

    init() { model = ScanModel(portfolio: owned, now: stepping()) }

    /// Finds the card and gives its row in the list.
    @discardableResult
    private func scan(_ card: Card) -> RecentScan {
        model.receive(accept(card))
        return model.recent[0]
    }

    private func entry(_ version: String, of card: Card = pineco) -> PortfolioEntry {
        owned.entries.first { $0.card.id == card.id && $0.version == version }!
    }

    @Test func panelAndListShowTheSame() {
        let row = scan(pineco)
        model.add()
        #expect(model.rows == ["Pineco, normal 1"])
        #expect(model.undo(from: row.id, version: "normal"))
        #expect(model.result?.addedCount == 0)
        #expect(model.add(to: row.id, version: "normal"))
        #expect(model.add(to: row.id, version: "normal"))
        #expect(model.result?.addedCount == 2)
        model.undo()
        #expect(model.rows == ["Pineco, normal 1"])
        // And it is still there after the list was left and other cards were scanned.
        scan(eevee)
        #expect(model.rows == ["Eevee, normal 0", "Pineco, normal 1"])
        #expect(model.addedScans == 1)
    }

    @Test func addingFromThePreviewMarksTheList() {
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        model.preview(eevee)
        #expect(model.addPreviewed(version: "reverse"))
        #expect(model.rows == ["Eevee, reverse 1"])
        #expect(model.result?.scan == model.recent[0].id)
    }

    @Test func copiesFromBeforeAreNotMarked() {
        owned.add(pineco, version: "normal")
        owned.add(pineco, version: "reverse")
        let row = scan(pineco)
        #expect(model.rows == ["Pineco, normal 0"])
        #expect(model.ownership(of: row) == .owned(2))
        model.add()
        #expect(model.ownership(of: row) == .total(3))
        #expect(model.result?.ownership == .total(3))
        #expect(!owned.undo(scan: UUID(), version: "normal"))
        model.undo()
        #expect(!model.undo())
        #expect(owned.owned(pineco.id) == ["normal": 1, "reverse": 1])
    }

    @Test func onlyWhatWasAddedHereIsNotToldTwice() {
        let row = scan(pineco)
        #expect(model.ownership(of: row) == .none)
        model.add()
        model.add()
        #expect(model.ownership(of: row) == .none)
    }

    @Test func theSameCardTwiceHasItsOwnCopies() {
        let first = scan(pineco)
        model.add()
        scan(eevee)
        let second = scan(pineco)
        #expect(second.id != first.id)
        #expect(model.rows == ["Pineco, normal 0", "Eevee, normal 0", "Pineco, normal 1"])
        #expect(model.ownership(of: second) == .owned(1))
        model.add()
        model.add()
        #expect(model.rows == ["Pineco, normal 2", "Eevee, normal 0", "Pineco, normal 1"])
        #expect(model.ownership(of: first) == .total(3))
        #expect(model.undo(from: first.id, version: "normal"))
        #expect(!model.undo(from: first.id, version: "normal"))
        #expect(model.rows == ["Pineco, normal 2", "Eevee, normal 0", "Pineco, normal 0"])
        #expect(owned.owned(pineco.id) == ["normal": 2])
    }

    @Test func severalVersionsFromOneScan() {
        let row = scan(pineco)
        model.select(version: "reverse")
        model.add()
        model.add(to: row.id, version: "normal")
        model.add(to: row.id, version: "reverse")
        #expect(model.rows == ["Pineco, normal 1, reverse 2"])
        #expect(model.result?.added == ["normal": 1, "reverse": 2])
        #expect(model.undo(from: row.id, version: "reverse"))
        #expect(model.rows == ["Pineco, normal 1, reverse 1"])
        #expect(model.undo(from: row.id, version: "reverse"))
        #expect(model.rows == ["Pineco, normal 1"])
        #expect(model.undo(from: row.id, version: "normal"))
        // The one that was undone last stays.
        #expect(model.rows == ["Pineco, normal 0"])
        model.add(to: row.id, version: "reverse")
        model.undo(from: row.id, version: "reverse")
        #expect(model.rows == ["Pineco, reverse 0"])
        #expect(model.result?.version == "reverse")
    }

    @Test(arguments: [0, 2])
    func aLoweredQuantityTakesTheNewestCopies(before: Int) {
        for _ in 0..<before { owned.add(pineco, version: "normal") }
        let first = scan(pineco)
        model.add()
        scan(eevee)
        let second = scan(pineco)
        model.add()
        model.add()
        owned.setQuantity(before + 10, of: entry("normal"))
        #expect(model.lines(first).map(\.added) == [1])
        // The newest are those that weren't scanned.
        owned.setQuantity(before + 10 - 2, of: entry("normal"))
        #expect(model.lines(first).map(\.added) == [1])
        #expect(model.lines(second).map(\.added) == [2])
        owned.setQuantity(before + 1, of: entry("normal"))
        #expect(model.lines(first).map(\.added) == [1])
        #expect(model.lines(second).map(\.added) == [0])
        owned.setQuantity(before, of: entry("normal"))
        #expect(owned.additions.isEmpty)
        #expect(!model.undo(from: first.id, version: "normal"))
        #expect(owned.owned(pineco.id)["normal", default: 0] == before)
    }

    /// What was on the screen is what is changed: one less takes a copy that was seen, one more adds one.
    @Test(arguments: [(0, 2, 2), (2, 3, 4)])
    func aStaleEntryChangesOnlyWhatItShowed(quantity: Int, marked: Int, left: Int) {
        let row = scan(pineco)
        model.add()
        let stale = entry("normal")
        model.add()
        model.add()
        owned.setQuantity(quantity, of: stale)
        #expect(model.lines(row).map(\.added) == [marked])
        #expect(owned.owned(pineco.id) == ["normal": left])
    }

    @Test func removedFromThePortfolio() {
        owned.add(pineco, version: "normal")
        let row = scan(pineco)
        model.add()
        model.add(to: row.id, version: "reverse")
        owned.remove(entry("normal"))
        #expect(model.rows == ["Pineco, reverse 1"])
        #expect(model.ownership(of: row) == .none)
    }

    @Test(arguments: [false, true])
    func theVersionChangedInThePortfolio(merged: Bool) {
        if merged { owned.add(pineco, version: "reverse") }
        let row = scan(pineco)
        model.add()
        model.add()
        _ = owned.changeVersion(of: entry("normal"), to: "reverse")
        #expect(model.rows == ["Pineco, reverse 2"])
        #expect(model.undo(from: row.id, version: "reverse"))
        #expect(model.undo(from: row.id, version: "reverse"))
        #expect(!model.undo(from: row.id, version: "reverse"))
        #expect(owned.owned(pineco.id) == (merged ? ["reverse": 1] : [:]))
    }

    @Test func rejectingUndoesEveryVersion() {
        owned.add(pineco, version: "normal")
        let row = scan(pineco)
        model.add()
        model.add(to: row.id, version: "reverse")
        model.add(to: row.id, version: "reverse")
        model.reject()
        #expect(model.rows == [])
        #expect(owned.owned(pineco.id) == ["normal": 1])
        #expect(owned.additions.isEmpty)
    }

    @Test func rejectingAlsoForgetsItsRemoval() {
        scan(eevee)
        let row = scan(pineco)
        model.remove([row.id])
        model.reject()
        #expect(model.lastRemoval == nil)
        #expect(model.rows == ["Eevee, normal 0"])
    }
}

struct DoubleTaps {
    private final class Clock { var time = Date(timeIntervalSince1970: 0) }

    private let owned = portfolio()
    private let clock = Clock()
    private let model: ScanModel

    init() {
        model = ScanModel(portfolio: owned, now: { [clock] in clock.time })
        model.receive(accept(pineco))
    }

    @Test func addOneThenAnotherAfterThePause() {
        #expect(model.add())
        clock.time += 0.3
        #expect(!model.add())
        #expect(!model.add(to: model.recent[0].id, version: "reverse"))
        #expect(!model.undo())
        #expect(!owned.saveFailed)
        #expect(owned.owned(pineco.id) == ["normal": 1])
        clock.time += 0.3
        #expect(model.add())
        #expect(owned.owned(pineco.id) == ["normal": 2])
    }

    @Test func settingTheClockBackHoldsNothingUp() {
        model.add()
        clock.time -= 3600
        #expect(model.add())
        #expect(owned.owned(pineco.id) == ["normal": 2])
    }

    @Test func undoOne() {
        model.add()
        clock.time += 1
        model.add()
        clock.time += 1
        #expect(model.undo())
        #expect(!model.undo())
        #expect(owned.owned(pineco.id) == ["normal": 1])
    }

    @Test func anotherScanIsNotHeldUp() {
        let first = model.recent[0]
        model.add()
        model.receive(accept(eevee))
        #expect(model.add())
        #expect(!model.add(to: first.id, version: "normal"))
    }

    @Test func thePreviewsAddCounts() {
        model.receive(ScanUpdate(event: .choose([eevee]), present: true))
        model.preview(eevee)
        model.addPreviewed(version: "normal")
        #expect(!model.add())
        #expect(owned.owned(eevee.id) == ["normal": 1])
    }
}

struct FailedSaves {
    private let url = FileManager.default.temporaryDirectory.appending(path: "AppLogicTests-\(UUID().uuidString)/p.sqlite")

    /// A portfolio, and a rule added from outside that makes changes fail.
    private func scanned() throws -> (Portfolio, ScanModel, () throws -> Void) {
        let owned = portfolio(try PortfolioDatabase(url: url, owner: "me"))
        let model = ScanModel(portfolio: owned, now: stepping())
        model.receive(accept(pineco))
        let path = url.path
        return (owned, model, {
            try DatabaseQueue(path: path).write { db in
                for change in ["INSERT", "UPDATE", "DELETE"] {
                    try db.execute(sql: "CREATE TRIGGER no\(change) BEFORE \(change) ON copy BEGIN SELECT RAISE(ABORT, 'no'); END")
                }
            }
        })
    }

    @Test func aFailedAddMarksNothing() throws {
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let (owned, model, breakIt) = try scanned()
        try breakIt()
        #expect(!model.add())
        #expect(!model.add(to: model.recent[0].id, version: "reverse"))
        #expect(owned.saveFailed)
        #expect(model.rows == ["Pineco, normal 0"])
    }

    @Test func failedChangesKeepTheMarks() throws {
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let (owned, model, breakIt) = try scanned()
        model.add()
        model.add()
        let entry = owned.entries[0]
        try breakIt()
        #expect(!model.undo())
        #expect(owned.saveFailed)
        #expect(!model.undo(from: model.recent[0].id, version: "normal"))
        #expect(!owned.setQuantity(1, of: entry))
        #expect(owned.changeVersion(of: entry, to: "reverse") == nil)
        #expect(!owned.remove(entry))
        #expect(model.rows == ["Pineco, normal 2"])
    }

    @Test func aCardIsNotRejectedWhileItsCopiesStay() throws {
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let (owned, model, breakIt) = try scanned()
        model.add()
        try breakIt()
        model.reject()
        #expect(model.result?.card == pineco)
        #expect(model.result?.addedCount == 1)
        #expect(model.rows == ["Pineco, normal 1"])
        #expect(owned.saveFailed)
    }
}

struct RemovingFromTheList {
    private let owned = portfolio()
    private let model: ScanModel
    private let cards = (1...4).map { card("sv01-00\($0)", name: "\($0)") }

    /// 4, 3, 2, 1 in the list; 3 and 1 added.
    init() {
        model = ScanModel(portfolio: owned, now: stepping())
        for (number, card) in cards.enumerated() {
            model.receive(accept(card))
            if number % 2 == 0 { model.add() }
        }
    }

    private var names: [String] { model.recent.map(\.card.name) }
    private func id(_ name: String) -> UUID { model.recent.first { $0.card.name == name }!.id }

    @Test func oneAddedAllAndBackInTurn() {
        let before = owned.entries, result = model.result
        #expect(model.addedScans == 2)
        #expect(model.lastRemoval == nil)
        model.remove([id("2")])
        #expect(names == ["4", "3", "1"])
        #expect(model.lastRemoval == 1)
        model.removeAdded()
        #expect(names == ["4"])
        #expect(model.lastRemoval == 2)
        #expect(model.addedScans == 0)
        model.removeAdded()
        model.remove([UUID()])
        model.removeAll()
        #expect(names == [])
        #expect(model.lastRemoval == 1)
        #expect(owned.entries == before)
        #expect(model.result == result)
        model.undoRemoval()
        #expect(names == ["4"])
        model.undoRemoval()
        #expect(names == ["4", "3", "1"])
        model.undoRemoval()
        #expect(names == ["4", "3", "2", "1"])
        #expect(model.lastRemoval == nil)
        model.undoRemoval()
        #expect(model.addedScans == 2)
    }

    @Test func aNewScanEndsTheOfferToUndo() {
        model.remove([id("2")])
        // The same card again is no new scan.
        model.receive(accept(cards[3]))
        #expect(model.lastRemoval == 1)
        model.receive(accept(card("sv01-009", name: "9")))
        #expect(model.lastRemoval == nil)
        #expect(names == ["9", "4", "3", "1"])
    }

    @Test func theCurrentCardScannedAgainIsListedAgain() {
        let current = model.result!.scan
        model.remove([current])
        #expect(model.result?.scan == current)
        model.receive(accept(cards[3]))
        #expect(model.recent.first?.id == current)
        #expect(names == ["4", "3", "2", "1"])
        #expect(model.lastRemoval == nil)
    }

    @Test func addingOnThePanelListsItAgain() {
        model.remove([model.result!.scan])
        model.add()
        #expect(names == ["4", "3", "2", "1"])
        #expect(model.addedScans == 3)
    }
}
