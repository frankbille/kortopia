import Foundation
import Testing
@testable import KortopiaKit

/// The comparison of a trade is kept beside the portfolio, and is nothing to the portfolio or the server.
@Suite struct TradeStorageTests {
    private let ours = TradeCard(card: card(), side: .ours, version: "reverse", condition: "good", copy: "a-copy", versionChosen: true,
                                 conditionChosen: true, place: 1)
    private let theirs = TradeCard(card: card("sv01-002"), side: .theirs, version: "", numberOnly: true, place: 2)

    @Test func savedReplacedAndRemoved() throws {
        let database = try PortfolioDatabase.inMemory()
        try database.saveTrade([ours, theirs])
        #expect(try database.tradeCards() == [theirs, ours])
        var moved = ours
        moved.side = .theirs
        moved.copy = nil
        moved.place = 3
        try database.saveTrade([moved])
        #expect(try database.tradeCards() == [moved, theirs])
        try database.saveTrade([], removing: [theirs.id, UUID()])
        #expect(try database.tradeCards() == [moved])
        try database.saveTrade([theirs], removing: [moved.id])
        #expect(try database.tradeCards() == [theirs])
    }

    @Test func thePortfolioAndTheQueueStayAsTheyAre() async throws {
        let database = try PortfolioDatabase.inMemory()
        try database.pretendSent()
        try database.add(card(), version: "normal", count: 2)
        let entries = try database.entries()
        try database.saveTrade([ours, theirs])
        try database.saveTrade([], removing: [ours.id])
        #expect(try database.entries() == entries)
        #expect(try database.unsent() == 2)
        let request = try await database.nextRequest()
        #expect(request.changes.map(\.type) == [.add, .add])
        let body = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        #expect(!body.contains("trade") && !body.contains("sv01-002") && !body.contains(theirs.id.uuidString))
    }

    @Test func keptInTheFile() throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        let database = try PortfolioDatabase(url: url, owner: "mira")
        try database.saveTrade([ours, theirs])
        database.close()
        #expect(try PortfolioDatabase(url: url, owner: "mira").tradeCards() == [theirs, ours])
    }

    @Test func goneWhenTheUserSignsOut() throws {
        let server = PretendServer()
        let phone = try Phone(server)
        try phone.portfolio.saveTrade([ours, theirs])
        phone.portfolio.close()
        try phone.store.signOut(phone.connection)
        for user in ["theo", "mira"] {
            let account = try phone.store.signIn(ServerSession(key: user, user: ServerUser(id: user, username: user)), to: server.address)
            #expect(try phone.store.portfolio(of: account).tradeCards().isEmpty)
            try phone.store.signOut(phone.store.connection(for: account))
        }
    }
}
