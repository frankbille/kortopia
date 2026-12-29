import Foundation
import GRDB
import Testing
@testable import AppLogic
@testable import KortopiaKit

struct PortfolioCareTests {
    /// The card is saved, but reading it back fails: told "not saved", the user adds it once more.
    @Test func aCardThatIsSavedIsNotReportedAsNotSaved() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Review-\(UUID().uuidString)"), url = folder.appending(path: "p.sqlite")
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = try PortfolioDatabase(url: url, owner: "me")
        let owned = Portfolio(catalog: .inMemory()) { database }
        // The one open reader is busy, and a new one can't be opened.
        let busy = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let db = database.db
        Thread.detachNewThread {
            try? db.read { _ in busy.signal(); done.wait() }
        }
        await Task.detached { Self.wait(busy) }.value
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let told = owned.add(card(), version: "normal", scan: UUID())
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        done.signal()
        let saved = try database.entries().reduce(0) { $0 + $1.quantity }
        #expect(told == (saved == 1), "told \(told), saved \(saved)")
        if !told { owned.add(card(), version: "normal", scan: UUID()) }
        await owned.reload() // as after the next sync
        #expect(owned.owned(card().id) == ["normal": 1])
    }

    private nonisolated static func wait(_ semaphore: DispatchSemaphore) { semaphore.wait() }

    /// A version was changed once. Much later another card of the old version is open on the screen, and goes.
    @Test func anOpenCardDoesNotTurnIntoAnotherOneWhenItGoes() throws {
        let database = try PortfolioDatabase.inMemory(), owned = portfolio(database)
        owned.add(card(), version: "normal")
        _ = owned.changeVersion(of: owned.entries[0], to: "reverse")
        owned.add(card(), version: "normal")
        let open = owned.entries.first { $0.version == "normal" }!
        #expect(owned.current(open.id) == open)
        owned.remove(open) // or by another device, and then a sync
        #expect(owned.current(open.id) == nil)
    }

    /// Two taps on minus before the screen has been drawn again.
    @Test func twoQuickTapsOnMinusTakeTwo() throws {
        let owned = portfolio()
        for _ in 0..<3 { owned.add(card(), version: "normal") }
        let shown = owned.entries[0]
        owned.setQuantity(shown.quantity - 1, of: shown)
        owned.setQuantity(shown.quantity - 1, of: shown)
        #expect(owned.entries[0].quantity == 1)
    }
}
