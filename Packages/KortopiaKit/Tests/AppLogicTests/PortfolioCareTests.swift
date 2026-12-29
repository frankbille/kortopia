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

    /// The larger view of a found card is open while a sync brings an answer about the card, a price, and another name for it.
    @Test func whatTheServerSendsDoesNotTouchTheOpenLargerView() async throws {
        let database = try PortfolioDatabase.inMemory(), catalog = Catalog.inMemory(), owned = portfolio(database, catalog: catalog)
        let model = ScanModel(portfolio: owned, now: stepping()), pineco = card()
        // Changes are only sent when the portfolio has come once.
        _ = try await database.save(PortfolioAnswer(cursor: "0", more: false, refused: [], copies: [], removed: []), to: database.nextRequest())
        model.receive(ScanUpdate(event: .accept(pineco, how: .number), present: true))
        model.add()
        let first = try await database.nextRequest()
        #expect(first.changes.map(\.version) == ["normal"])
        model.previewFound()
        model.select(version: "reverse")

        let copies = first.changes.map { PortfolioAnswer.Copy(id: $0.copy, card: $0.card!, version: $0.version!, condition: "", addedAt: $0.at) }
        _ = try await database.save(PortfolioAnswer(cursor: "1", more: false, refused: [], copies: copies, removed: []), to: first)
        try catalog.store(CatalogSet(id: "en/sv01", name: "Another", releaseDate: "2023-03-31", official: 198, cards: [SavedCard(card(name: "Another", versions: ["holo"]))]))
        try catalog.store(CardPrices(cardID: pineco.id, prices: [euro(3, "reverse")]))
        await owned.reload()
        await owned.prices.reload()

        #expect(model.previewed == pineco)
        guard case .found(let result) = model.state else { return #expect(Bool(false), "\(model.state)") }
        #expect(result.card == pineco && result.version == "reverse" && result.added == ["normal": 1])
        #expect(result.prices?.value(for: "reverse") == 3)
        #expect(model.addPreviewed(version: "reverse"))
        #expect(owned.owned(pineco.id) == ["normal": 1, "reverse": 1])
        // Only the new one is still to be sent.
        #expect(try await database.nextRequest().changes.map(\.version) == ["reverse"])
    }
}
