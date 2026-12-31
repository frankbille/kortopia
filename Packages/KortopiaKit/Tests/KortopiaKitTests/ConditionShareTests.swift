import Foundation
import GRDB
import Testing
@testable import KortopiaKit

/// The server's shares.
private let usual = ["mint": 100, "near-mint": 100, "excellent": 90, "good": 75, "light-played": 55, "played": 40, "poor": 30]

/// What a copy is worth in a condition. The table is the server's: the two have to agree to the cent.
struct ConditionShareRule {
    private let shares = ConditionShares(usual)
    private let price = VersionPrice(version: "normal", eur: 12.50, eurLow: 4)

    @Test(arguments: [("", 1250), ("mint", 1250), ("near-mint", 1250), ("excellent", 1125), ("good", 938), ("light-played", 688), ("played", 500),
                      ("poor", 375)])
    func theShareIsRoundedUp(condition: String, cents: Int) {
        #expect(shares.cents(of: price, condition: condition, graded: false) == cents)
    }

    @Test func eachCopyIsRoundedByItself() {
        #expect(shares.cents(of: price, condition: "good", graded: false)! * 2 == 1876)
    }

    @Test func aCentStaysACent() {
        #expect(shares.cents(of: VersionPrice(version: "normal", eur: 0.01), condition: "poor", graded: false) == 1)
    }

    @Test func theLowestOfferIsThePriceAsItIs() {
        let low = VersionPrice(version: "normal", eurLow: 4)
        for condition in ["", "mint", "good", "poor"] {
            #expect(shares.cents(of: low, condition: condition, graded: false) == 400)
            #expect(shares.share(of: low, condition: condition, graded: false) == nil)
        }
    }

    @Test(arguments: ["", "mint", "near-mint", "excellent", "good", "light-played", "played", "poor", "psa-10"])
    func aGradedCopyIsWorthThePriceAsItIs(condition: String) {
        #expect(shares.cents(of: price, condition: condition, graded: true) == 1250)
        #expect(shares.share(of: price, condition: condition, graded: true) == nil)
        #expect(shares.cents(of: VersionPrice(version: "normal", eurLow: 4), condition: condition, graded: true) == 400)
        #expect(shares.cents(of: VersionPrice(version: "normal"), condition: condition, graded: true) == nil)
    }

    @Test func withoutASharePricesAreAsTheyAre() {
        for condition in ["", "good", "poor"] { #expect(ConditionShares().cents(of: price, condition: condition, graded: false) == 1250) }
        #expect(shares.cents(of: price, condition: "psa-10", graded: false) == 1250 && shares.share(of: price, condition: "psa-10", graded: false) == nil)
        #expect(ConditionShares(["good": 75]).cents(of: price, condition: "poor", graded: false) == 1250)
    }

    @Test func noPriceIsWorthNothingThatCanBeSaid() {
        #expect(shares.cents(of: VersionPrice(version: "normal"), condition: "good", graded: false) == nil)
    }
}

/// The shares as they are kept on the phone, and as they come from the server.
@Suite struct ConditionSharesKept {
    let database = try! PortfolioDatabase.inMemory()
    let url = temporaryDirectory().appending(path: "portfolio.sqlite")

    private func answer(_ shares: [String: Int]?, cursor: String = "1.1.~", copies: [PortfolioAnswer.Copy] = []) -> PortfolioAnswer {
        PortfolioAnswer(cursor: cursor, more: false, refused: [], copies: copies, removed: [], conditionShares: shares)
    }

    private let copy = PortfolioAnswer.Copy(id: "a", card: card(), version: "normal", condition: "good", addedAt: 1000)

    private func save(_ answer: PortfolioAnswer, in database: PortfolioDatabase) async throws -> Bool {
        try await database.save(answer, to: database.nextRequest())
    }

    @Test func noneBeforeTheServerHasSaid() throws {
        #expect(try database.shares() == ConditionShares())
    }

    @Test func onlyOtherSharesAreAChangeToo() async throws {
        #expect(try await save(answer(usual), in: database))
        #expect(try database.shares() == ConditionShares(usual))
        #expect(try await !save(answer(usual), in: database))
        #expect(try await save(answer(["good": 70]), in: database))
        #expect(try database.shares() == ConditionShares(["good": 70]))
    }

    @Test func anAnswerWithoutThemForgetsThem() async throws {
        _ = try await save(answer(usual), in: database)
        #expect(try await save(answer(nil), in: database))
        #expect(try database.shares() == ConditionShares())
        #expect(try await !save(answer(nil), in: database))
    }

    @Test func theyAreSavedWithTheCopiesAndTheCursorOrNotAtAll() async throws {
        try await database.db.write { try $0.execute(sql: "CREATE TRIGGER full BEFORE INSERT ON conditionShare BEGIN SELECT RAISE(ABORT, 'full'); END") }
        await #expect(throws: DatabaseError.self) { try await save(answer(usual, copies: [copy]), in: database) }
        #expect(try database.entries().isEmpty)
        #expect(try !database.isComplete())
        #expect(try await database.nextRequest().cursor == nil)
        try await database.db.write { try $0.execute(sql: "DROP TRIGGER full") }
        #expect(try await save(answer(usual, copies: [copy]), in: database))
        #expect(try database.entries().count == 1 && database.shares() == ConditionShares(usual))
        #expect(try await database.nextRequest().cursor == "1.1.~")
    }

    @Test func theyAreThereAfterReopening() async throws {
        let first = try PortfolioDatabase(url: url, owner: "mira")
        _ = try await save(answer(usual), in: first)
        first.close()
        #expect(try PortfolioDatabase(url: url, owner: "mira").shares() == ConditionShares(usual))
    }

    @Test func aVersion1DatabaseHasNone() throws {
        try fixture("v1.sqlite").write(to: url)
        let database = try PortfolioDatabase(url: url, owner: "mira")
        #expect(try database.shares() == ConditionShares())
        #expect(try database.entries().map(\.quantity) == [1, 1, 2])
    }

    @Test func opensAVersion2Database() async throws {
        try fixture("v2.sqlite").write(to: url)
        try Data().write(to: URL(filePath: url.path + "-wal")) // as the app leaves it
        let database = try PortfolioDatabase(url: url, owner: "mira")
        let entries = try database.entries()
        #expect(entries.map(\.card.id) == ["en/sv01-004", "en/sv01-003", "en/sv01-001"])
        #expect(entries.map(\.version) == ["normal", "reverse", "normal"])
        #expect(entries[2].copies.map(\.condition) == ["played", "near-mint"])
        #expect(try database.shares() == ConditionShares(usual))
        #expect(try database.isComplete())
        #expect(try database.unsent() == 3)
        let request = try await database.nextRequest()
        #expect(request.cursor == "1.1.~" && request.changes.map(\.type) == [.add, .change, .remove])
    }

    @Test func aSyncWithOnlyOtherSharesSaysThatThePortfolioChanged() async throws {
        let server = PretendServer()
        let phone = try Phone(server)
        func told() async throws -> Int {
            try await phone.engine.sync(.portfolio)
            return phone.changed.withLock { $0.filter { $0 == .portfolio }.count }
        }
        #expect(try await told() == 1) // the first time
        #expect(try await told() == 1)
        server.change { $0.shares = usual }
        #expect(try await told() == 2)
        #expect(try phone.portfolio.shares() == ConditionShares(usual))
        #expect(try await told() == 2)
        server.change { $0.shares = nil }
        #expect(try await told() == 3)
        #expect(try phone.portfolio.shares() == ConditionShares())
    }
}
