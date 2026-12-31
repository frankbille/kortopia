import Foundation
import GRDB
import Testing
import os
@testable import KortopiaKit

private let moss = Grading(company: "moss", grade: "9", number: "00000123")
private let cove = Grading(company: "cove", grade: "pristine-10", number: "ABC00042")

private extension Phone {
    var gradings: [String: Grading] {
        get throws {
            Dictionary(uniqueKeysWithValues: try portfolio.entries().flatMap(\.copies).compactMap { copy in copy.grading.map { (copy.id, $0) } })
        }
    }

    var conditions: [String: String] {
        get throws { Dictionary(uniqueKeysWithValues: try portfolio.entries().flatMap(\.copies).map { ($0.id, $0.condition) }) }
    }

    func sync() async throws { try await engine.sync(.portfolio) }

    /// As when the app is closed and opened again.
    func reopened() throws -> (portfolio: PortfolioDatabase, engine: SyncEngine) {
        portfolio.close()
        let again = try store.portfolio(of: connection.account)
        return (again, SyncEngine(server: connection, portfolio: again, catalog: catalog) { _ in })
    }

    /// As the app from before gradings leaves it: it has gone past copies that were graded elsewhere.
    func forgetGradings() throws {
        try portfolio.db.write { db in
            try db.execute(sql: "DELETE FROM gradingList")
            try db.execute(sql: "UPDATE copy SET gradingCompany = NULL, grade = NULL, gradingNumber = NULL")
        }
    }
}

extension PretendServer {
    func gradings(_ user: String = "mira") -> [String: Grading] {
        copies(user).compactMapValues { copy in copy.grading.map { Grading(company: $0["company"]!, grade: $0["grade"]!, number: $0["number"]) } }
    }

    /// The bodies of the sync requests, from this one on.
    func bodies(from first: Int = 0) -> [[String: Any]] {
        change { Array($0.requests.dropFirst(first)) }.filter { $0.path == "/portfolio/sync" }.map {
            try! JSONSerialization.jsonObject(with: $0.body!) as! [String: Any]
        }
    }

    func changes(from first: Int = 0) -> [[String: Any]] { bodies(from: first).flatMap { $0["changes"] as! [[String: Any]] } }

    var requestCount: Int { change { $0.requests.count } }
}

/// A grading is never lost, never mixed from two, and never keeps a card from reaching the server.
@Suite(.timeLimit(.minutes(1))) struct GradingSyncTests {
    let server = PretendServer()

    init() { server.takeGradings() }

    /// The server and these phones have the same copies with the same gradings and conditions, and nothing waits.
    private func agree(_ phones: Phone..., sourceLocation: SourceLocation = #_sourceLocation) throws {
        let there = server.copies("mira")
        for phone in phones {
            #expect(try phone.copies == there.mapValues(\.version), sourceLocation: sourceLocation)
            #expect(try phone.conditions == there.mapValues(\.condition), sourceLocation: sourceLocation)
            #expect(try phone.gradings == server.gradings(), sourceLocation: sourceLocation)
            #expect(try phone.portfolio.unsent() == 0, sourceLocation: sourceLocation)
        }
    }

    /// Two phones that both have these copies.
    private func two(_ count: Int = 1) async throws -> (phone: Phone, tablet: Phone, ids: [String]) {
        let phone = try Phone(server), tablet = try Phone(server)
        let ids = try phone.portfolio.add(card(), version: "normal", count: count)
        try await phone.sync()
        try await tablet.sync()
        return (phone, tablet, ids)
    }

    @Test(arguments: [false, true]) func gradedOfflineArrivesLaterAndIsSeenOnTheOtherPhone(answerLost: Bool) async throws {
        let (phone, tablet, ids) = try await two(2)
        try phone.portfolio.change([ids[0]], grading: moss)
        server.change { $0.trouble = [answerLost ? .loseAnswer : .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await phone.sync() }
        #expect(try phone.portfolio.unsent() == 1)
        let before = server.requestCount
        try await phone.sync()
        let sent = server.changes(from: before)
        #expect(sent.count == 1 && Set(sent[0].keys) == ["id", "type", "copy", "grading", "at"])
        #expect(sent[0]["grading"] as? [String: String] == ["company": "moss", "grade": "9", "number": "00000123"])
        try await tablet.sync()
        #expect(try tablet.gradings == [ids[0]: moss])
        try agree(phone, tablet)
    }

    @Test func theNumberGoesWithEachNewGradeAndTheConditionIsKept() async throws {
        let (phone, tablet, ids) = try await two()
        try phone.portfolio.change(ids, condition: "good")
        try phone.portfolio.change(ids, grading: moss)
        try await phone.sync()
        func send(_ grading: Grading?) async throws -> [String: String]? {
            try phone.portfolio.change(ids, grading: grading)
            let before = server.requestCount
            try await phone.sync()
            let sent = server.changes(from: before)
            #expect(sent.count == 1 && sent[0]["condition"] == nil && sent[0]["version"] == nil)
            #expect(server.copies("mira")[ids[0]]?.condition == "good")
            return sent.first?["grading"] as? [String: String]
        }
        #expect(try await send(Grading(company: "moss", grade: "10", number: moss.number)) == ["company": "moss", "grade": "10", "number": "00000123"])
        #expect(try await send(Grading(company: "moss", grade: "10")) == ["company": "moss", "grade": "10"])
        #expect(server.gradings()[ids[0]]?.number == nil)
        #expect(try await send(nil) == ["company": ""])
        #expect(server.copies("mira")[ids[0]]?.grading == nil)
        try await tablet.sync()
        #expect(try tablet.gradings.isEmpty && tablet.conditions == [ids[0]: "good"])
        try agree(phone, tablet)
    }

    @Test func whatIsSetToWhatItIsQueuesNothing() async throws {
        let (phone, _, ids) = try await two()
        try phone.portfolio.change(ids, grading: nil)
        #expect(try phone.portfolio.unsent() == 0)
        try phone.portfolio.change(ids, grading: moss)
        try await phone.sync()
        try phone.portfolio.change(ids, grading: moss)
        #expect(try phone.portfolio.unsent() == 0)
        // An empty number is no number.
        #expect(Grading(company: "moss", grade: "9", number: "") == Grading(company: "moss", grade: "9"))
    }

    @Test func aConditionOnOnePhoneAndAGradingOnTheOtherAreBothKept() async throws {
        let (phone, tablet, ids) = try await two()
        try phone.portfolio.change(ids, condition: "played")
        try tablet.portfolio.change(ids, grading: moss)
        for device in [phone, tablet, phone] { try await device.sync() }
        #expect(server.copies("mira")[ids[0]]?.condition == "played" && server.gradings() == [ids[0]: moss])
        try agree(phone, tablet)
    }

    @Test(arguments: [false, true]) func ofTwoGradingsTheLastToArriveCountsWithAllOfIt(tabletLast: Bool) async throws {
        let (phone, tablet, ids) = try await two()
        try phone.portfolio.change(ids, grading: moss)
        // Without a number, so that the other one's can't end up beside it.
        try tablet.portfolio.change(ids, grading: Grading(company: "cove", grade: "9"))
        let order = tabletLast ? [phone, tablet] : [tablet, phone]
        for device in order + order { try await device.sync() }
        #expect(server.gradings() == [ids[0]: tabletLast ? Grading(company: "cove", grade: "9") : moss])
        try agree(phone, tablet)
    }

    @Test(arguments: [nil, Grading(company: "moss", grade: "10", number: "00000123"), Grading(company: "cove", grade: "9", number: "00000123"),
                      Grading(company: "moss", grade: "9", number: "00000124"), Grading(company: "moss", grade: "9")])
    func aCopyShownWithAnotherGradingChangesNothing(shown: Grading?) async throws {
        let (phone, _, ids) = try await two(2)
        try phone.portfolio.change(ids, grading: moss)
        try await phone.sync()
        let stale = [ShownCopy(id: ids[0], cardID: "en/sv01-001", version: "normal", condition: "", grading: moss),
                     ShownCopy(id: ids[1], cardID: "en/sv01-001", version: "normal", condition: "", grading: shown)]
        #expect(throws: PortfolioError.changed) { try phone.portfolio.change(stale, .remove) }
        #expect(throws: PortfolioError.changed) { try phone.portfolio.change(stale, .grading(cove)) }
        let cards = [TradeCard(card: card("sv01-002"), side: .theirs, version: "normal", place: 1)]
        try phone.portfolio.saveTrade(cards)
        #expect(throws: PortfolioError.changed) { _ = try phone.portfolio.finishTrade(cards, taking: stale) }
        #expect(try phone.gradings == [ids[0]: moss, ids[1]: moss] && phone.portfolio.tradeCards() == cards)
        #expect(try phone.portfolio.unsent() == 0)
    }

    @Test func aCopyShownAsGradedThatIsNotChangesNothing() async throws {
        let (phone, _, ids) = try await two()
        let stale = [ShownCopy(id: ids[0], cardID: "en/sv01-001", version: "normal", condition: "", grading: moss)]
        #expect(throws: PortfolioError.changed) { try phone.portfolio.change(stale, .grading(nil)) }
        #expect(try phone.portfolio.unsent() == 0)
    }

    @Test func aCopyIsGradedAsItWasShown() async throws {
        let (phone, _, ids) = try await two()
        let shown = ShownCopy(id: ids[0], cardID: "en/sv01-001", version: "normal", condition: "", grading: nil)
        try phone.portfolio.change([shown], .grading(moss))
        try await phone.sync()
        #expect(server.gradings() == [ids[0]: moss])
        try agree(phone)
    }

    // MARK: Never in an "add"

    @Test func aServerThatWasPutBackGetsTheCardAndThenTheGrading() async throws {
        let phone = try Phone(server)
        try await phone.sync()
        let backup = server.change { $0.users }
        let id = try phone.portfolio.add(card(), version: "normal", condition: "good")[0]
        try phone.portfolio.change([id], grading: moss)
        try await phone.sync()
        server.change { $0.users = backup; $0.epoch += 1 }
        try await phone.sync()
        #expect(server.gradings() == [id: moss] && server.copies("mira")[id]?.condition == "good")
        #expect(server.changes().filter { $0["type"] as? String == "add" }.count == 2)
        #expect(server.changes().allSatisfy { $0["type"] as? String != "add" || $0["grading"] == nil })
        try agree(phone)
    }

    /// The server was put back to before it knew the company.
    @Test func aRefusedGradingDoesNotTakeTheCardAlong() async throws {
        let phone = try Phone(server)
        try await phone.sync()
        let backup = server.change { $0.users }
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        try phone.portfolio.change([id], grading: moss)
        try await phone.sync()
        server.change { $0.users = backup; $0.epoch += 1 }
        server.takeGradings([PretendServer.companies[1]])
        let before = server.requestCount
        try await phone.sync()
        #expect(server.copies("mira")[id] != nil && server.gradings().isEmpty)
        #expect(try phone.portfolio.gradingCompanies().map(\.code) == ["cove"])
        #expect(server.requestCount - before < 8)
        #expect(server.changes().allSatisfy { $0["type"] as? String != "add" || $0["grading"] == nil })
        try agree(phone)
    }

    @Test(arguments: [("cove", "7", nil), ("moss", "9", "12"), ("quarry", "9", nil)] as [(String, String, String?)])
    func aRefusedChangeOfTheGradingEndsAsTheServerHasIt(company: String, grade: String, number: String?) async throws {
        let (phone, _, ids) = try await two()
        try phone.portfolio.change(ids, grading: moss)
        try await phone.sync()
        try phone.portfolio.change(ids, grading: Grading(company: company, grade: grade, number: number))
        let before = server.requestCount
        try await phone.sync()
        #expect(server.requestCount - before < 5)
        #expect(try phone.gradings == [ids[0]: moss])
        try agree(phone)
    }

    @Test func aRefusedCardThatIsGradedIsKeptWithItsGrading() async throws {
        let phone = try Phone(server)
        server.change { $0.refusedVersions = ["odd"] }
        let id = try phone.portfolio.add(card(), version: "odd")[0]
        try phone.portfolio.change([id], grading: moss)
        for _ in 0..<2 {
            let before = server.requestCount
            try await phone.sync()
            #expect(server.requestCount - before < 8)
            #expect(try phone.gradings == [id: moss] && phone.portfolio.unsent() == 1)
            #expect(server.copies("mira").isEmpty)
        }
        // Once it can be accepted, it comes along.
        server.change { $0.refusedVersions = [] }
        try phone.portfolio.change([id], to: "normal")
        try await phone.sync()
        #expect(server.gradings() == [id: moss])
        try agree(phone)
    }

    /// Enough changes that the "add" and the grading of one copy go in two requests.
    @Test func aRefusedCardWhoseGradingGoesInTheNextRequestEndsTheSync() async throws {
        let phone = try Phone(server)
        try await phone.sync()
        server.change { $0.refusedVersions = ["odd"] }
        try phone.portfolio.add(card("sv01-002"), version: "normal", count: 999, at: Date(timeIntervalSince1970: 1))
        let id = try phone.portfolio.add(card(), version: "odd", at: Date(timeIntervalSince1970: 2))[0]
        try phone.portfolio.change([id], grading: moss, at: Date(timeIntervalSince1970: 3))
        let before = server.requestCount
        try await phone.sync()
        #expect(server.requestCount - before < 20)
        #expect(try phone.gradings == [id: moss] && phone.portfolio.unsent() == 1)
        #expect(server.copies("mira").count == 999)
    }

    // MARK: A server from before gradings

    @Test func nothingWithAGradingIsSentToAnOlderServer() async throws {
        server.change { $0.gradingCompanies = nil }
        let (phone, tablet, ids) = try await two(2)
        try phone.portfolio.change([ids[0]], grading: moss)
        try phone.portfolio.change([ids[1]], condition: "good")
        let added = try phone.portfolio.add(card("sv01-002"), version: "normal")[0]
        try await phone.sync()
        #expect(server.changes().allSatisfy { $0["grading"] == nil })
        #expect(server.copies("mira")[ids[1]]?.condition == "good" && server.copies("mira")[added] != nil)
        #expect(try phone.gradings == [ids[0]: moss] && phone.portfolio.unsent() == 1)
        #expect(try phone.portfolio.gradingCompanies().isEmpty)
        // The copy comes again, without a grading.
        server.edit("mira", { $0.version = "reverse" }, copy: ids[0])
        try await phone.sync()
        #expect(try phone.copies[ids[0]] == "reverse" && phone.gradings == [ids[0]: moss] && phone.portfolio.unsent() == 1)

        server.takeGradings()
        try await phone.sync()
        #expect(server.gradings() == [ids[0]: moss])
        try await tablet.sync()
        try agree(phone, tablet)
    }

    @Test func whileTheFieldIsGoneTheListAndTheGradingsAreKept() async throws {
        let (phone, tablet, ids) = try await two(4)
        try phone.portfolio.change([ids[0], ids[1]], grading: moss)
        try await phone.sync()
        server.change { $0.gradingCompanies = nil }
        // It loses one of them, and another one is set there meanwhile.
        server.edit("mira", { $0.grading = nil }, copy: ids[0])
        server.edit("mira", { $0.grading = ["company": "cove", "grade": "9"] }, copy: ids[1])
        try phone.portfolio.change([ids[2]], grading: cove)
        try phone.portfolio.change([ids[3]], condition: "good")
        let before = server.requestCount
        try await phone.sync()
        // The request with a grading is refused, and the next one has none.
        let sent = server.bodies(from: before).map { ($0["changes"] as! [[String: Any]]).filter { $0["grading"] != nil }.count }
        #expect(sent.count == 2 && sent == [1, 0])
        #expect(server.copies("mira")[ids[3]]?.condition == "good")
        #expect(try phone.gradings == [ids[0]: moss, ids[1]: moss, ids[2]: cove])
        #expect(try phone.portfolio.gradingCompanies().map(\.code) == ["moss", "cove"])
        #expect(try phone.portfolio.unsent() == 1)
        // And again, when the phone knows it.
        let again = server.requestCount
        try await phone.sync()
        #expect(server.changes(from: again).isEmpty)

        server.takeGradings()
        try await phone.sync()
        #expect(server.gradings() == [ids[0]: moss, ids[1]: Grading(company: "cove", grade: "9"), ids[2]: cove])
        try await tablet.sync()
        try agree(phone, tablet)
    }

    @Test func aGradingRemovedWhileTheFieldIsGoneIsRemovedWhenItIsBack() async throws {
        let (phone, tablet, ids) = try await two()
        try phone.portfolio.change(ids, grading: moss)
        try await phone.sync()
        server.change { $0.gradingCompanies = nil }
        try phone.portfolio.add(card("sv01-002"), version: "normal")
        try await phone.sync()
        try phone.portfolio.change(ids, grading: nil)
        try await phone.sync()
        server.takeGradings()
        try await phone.sync()
        try await tablet.sync()
        #expect(server.gradings().isEmpty)
        try agree(phone, tablet)
    }

    /// It comes back without the company of a grading that it lost. The phone sends it again, and is refused.
    @Test(arguments: [false, true]) func aLostGradingThatIsRefusedIsNotSentForEver(changedThere: Bool) async throws {
        let (phone, _, ids) = try await two()
        try phone.portfolio.change(ids, grading: moss)
        try await phone.sync()
        server.change { $0.gradingCompanies = nil }
        try phone.portfolio.add(card("sv01-002"), version: "normal")
        try await phone.sync()
        server.takeGradings([PretendServer.companies[1]])
        // The copy comes at once, or only when everything is fetched once more.
        server.edit("mira", { $0.grading = nil; if changedThere { $0.condition = "good" } }, copy: ids[0])
        let before = server.requestCount
        try await phone.sync()
        try await phone.sync()
        #expect(server.requestCount - before < 10)
        #expect(server.changes(from: before).filter { $0["grading"] != nil }.count == 1)
        #expect(try phone.gradings.isEmpty)
        try agree(phone)
    }

    /// Something else in a request is wrong too: a server that takes gradings and answers 400 is still an error.
    @Test func anotherBadRequestIsStillAnError() async throws {
        let (phone, _, ids) = try await two()
        try phone.portfolio.change(ids, grading: moss)
        server.change { $0.trouble = [.status(400, "bad_request")] }
        await #expect(throws: ServerError.refused(status: 400, code: "bad_request")) { try await phone.sync() }
        #expect(try phone.portfolio.unsent() == 1 && phone.gradings == [ids[0]: moss])
        try await phone.sync()
        try agree(phone)
    }

    // MARK: The first time

    /// A phone from before gradings, with changes waiting, while another has graded copies that it has gone past. Its gradings come in pages of two.
    private func updated() async throws -> (phone: Phone, ids: [String]) {
        let (phone, tablet, ids) = try await two(7)
        try tablet.portfolio.change([ids[0], ids[3], ids[6]], grading: moss)
        try await tablet.sync()
        try await phone.sync()
        try phone.forgetGradings()
        try phone.portfolio.change([ids[1]], condition: "good")
        try phone.portfolio.change([ids[2]], grading: cove)
        server.change { $0.pageSize = 2 }
        return (phone, ids)
    }

    private func checkAllCame(_ phone: Phone, _ portfolio: PortfolioDatabase, _ ids: [String], sourceLocation: SourceLocation = #_sourceLocation) throws {
        let copies = try portfolio.entries().flatMap(\.copies)
        let gradings = Dictionary(uniqueKeysWithValues: copies.compactMap { copy in copy.grading.map { (copy.id, $0) } })
        #expect(gradings == server.gradings(), sourceLocation: sourceLocation)
        #expect(Set(copies.map(\.id)) == Set(server.copies("mira").keys), sourceLocation: sourceLocation)
        #expect(Dictionary(uniqueKeysWithValues: copies.map { ($0.id, $0.condition) }) == server.copies("mira").mapValues(\.condition),
                sourceLocation: sourceLocation)
        #expect(try portfolio.unsent() == 0, sourceLocation: sourceLocation)
        #expect(try portfolio.gradingCompanies().map(\.code) == ["moss", "cove"], sourceLocation: sourceLocation)
    }

    private func fetchesFromTheStart(from first: Int) -> Int { server.bodies(from: first).filter { $0["cursor"] == nil }.count }

    @Test func thePhoneSendsWhatWaitsAndThenFetchesEverythingOnceMore() async throws {
        let (phone, ids) = try await updated()
        #expect(try phone.gradings == [ids[2]: cove])
        let before = server.requestCount
        try await phone.sync()
        let bodies = server.bodies(from: before)
        // One of the gradings waits until the server has said that it takes them.
        #expect(bodies.first?["cursor"] != nil && !(bodies[0]["changes"] as! [Any]).isEmpty)
        let start = try #require(bodies.firstIndex { $0["cursor"] == nil })
        #expect(bodies[start...].allSatisfy { ($0["changes"] as! [Any]).isEmpty })
        #expect(bodies[..<start].flatMap { $0["changes"] as! [[String: Any]] }.count == 2)
        #expect(fetchesFromTheStart(from: before) == 1)
        #expect(bodies.count < 12) // the tests that cut it off go this far
        try checkAllCame(phone, phone.portfolio, ids)
        #expect(server.gradings() == [ids[0]: moss, ids[2]: cove, ids[3]: moss, ids[6]: moss])

        let again = server.requestCount
        try await phone.sync()
        #expect(server.requestCount - again == 1 && fetchesFromTheStart(from: again) == 0)
    }

    @Test(arguments: 0..<12, [false, true]) func catchingUpCanBeCutOffAnywhere(request: Int, answerLost: Bool) async throws {
        let (phone, ids) = try await updated()
        let counts = OSAllocatedUnfairLock(initialState: [Int]()), unsent = OSAllocatedUnfairLock(initialState: [Int]())
        let portfolio = phone.portfolio
        let look: PretendServer.Trouble = .meanwhile {
            let count = try portfolio.entries().reduce(0) { $0 + $1.quantity }, waiting = try portfolio.unsent()
            counts.withLock { $0.append(count) }
            unsent.withLock { $0.append(waiting) }
        }
        let before = server.requestCount
        server.change { $0.trouble = Array(repeating: look, count: request) + [answerLost ? .loseAnswer : .noAnswer] }
        try? await phone.sync()
        #expect(try portfolio.entries().reduce(0) { $0 + $1.quantity } == 7)
        // Two cards have something that waits, at most: it doesn't count all that hasn't come again.
        #expect(try portfolio.unsent() <= 2)
        server.change { $0.trouble = [] }
        let again = try phone.reopened()
        try await again.engine.sync(.portfolio)
        #expect(counts.withLock { $0.allSatisfy { $0 == 7 } } && unsent.withLock { $0.allSatisfy { $0 <= 2 } })
        try checkAllCame(phone, again.portfolio, ids)
        // Once, and once more if the answer to the first request of it was lost.
        #expect(fetchesFromTheStart(from: before) <= 2)
        let after = server.requestCount
        try await again.engine.sync(.portfolio)
        #expect(server.requestCount - after == 1 && fetchesFromTheStart(from: after) == 0)
    }

    @Test(arguments: 0..<10) func whatIsDoneWhileItCatchesUpIsKept(request: Int) async throws {
        let (phone, ids) = try await updated()
        let portfolio = phone.portfolio, added = OSAllocatedUnfairLock(initialState: [String]())
        let work: PretendServer.Trouble = .meanwhile {
            try portfolio.change([ids[4]], grading: cove)
            try portfolio.change([ids[5]], condition: "poor")
            try portfolio.remove([ids[6]])
            let new = try portfolio.add(card("sv01-002"), version: "normal")
            added.withLock { $0 = new }
        }
        server.change { $0.trouble = Array(repeating: .slow(.zero), count: request) + [work] }
        try await phone.sync()
        // It may be done sooner than that.
        try await phone.sync()
        let happened = !added.withLock(\.isEmpty)
        try checkAllCame(phone, phone.portfolio, ids)
        if happened {
            #expect(server.gradings()[ids[4]] == cove && server.copies("mira")[ids[5]]?.condition == "poor")
            #expect(server.copies("mira")[ids[6]] == nil && server.copies("mira").count == 7)
        }
    }

    @Test func aNewPhoneFetchesOnce() async throws {
        let (_, _, ids) = try await two(5)
        server.edit("mira", { $0.grading = ["company": "moss", "grade": "9"] }, copy: ids[0])
        server.change { $0.pageSize = 2 }
        let new = try Phone(server), before = server.requestCount
        try await new.sync()
        #expect(fetchesFromTheStart(from: before) == 1 && server.requestCount - before == 3)
        #expect(try new.gradings == [ids[0]: Grading(company: "moss", grade: "9")])
        try await new.sync()
        #expect(fetchesFromTheStart(from: before) == 1)
    }

    // MARK: The list

    @Test func theListIsSavedWithTheCopiesAndTheCursorOrNotAtAll() async throws {
        let database = try PortfolioDatabase.inMemory()
        let company = GradingCompany(code: "moss", name: "Moss", numberPattern: "^[0-9]+$", numberExample: "0", grades: [.init(code: "9", name: "9")])
        let copy = PortfolioAnswer.Copy(id: "a", card: card(), version: "normal", condition: "", grading: moss, addedAt: 1000)
        func save(_ companies: [GradingCompany], cursor: String, copies: [PortfolioAnswer.Copy] = []) async throws -> Bool {
            let answer = PortfolioAnswer(cursor: cursor, more: false, refused: [], copies: copies, removed: [], gradingCompanies: companies)
            return try await database.save(answer, to: database.nextRequest())
        }
        try await database.db.write { try $0.execute(sql: "CREATE TRIGGER full BEFORE INSERT ON gradingList BEGIN SELECT RAISE(ABORT, 'full'); END") }
        await #expect(throws: DatabaseError.self) { try await save([company], cursor: "1.1.~", copies: [copy]) }
        #expect(try database.entries().isEmpty && database.gradingCompanies().isEmpty)
        #expect(try await database.nextRequest().cursor == nil)
        try await database.db.write { try $0.execute(sql: "DROP TRIGGER full") }
        #expect(try await save([company], cursor: "1.1.~", copies: [copy]))
        #expect(try database.gradingCompanies() == [company] && database.entries().count == 1)
        #expect(try await database.nextRequest().cursor == "1.1.~")
        #expect(try await !save([company], cursor: "1.2.~"))
        // In place of the one from before.
        let other = GradingCompany(code: "cove", name: "Cove", numberPattern: "^[0-9]+$", numberExample: "0", grades: [])
        #expect(try await save([other], cursor: "1.3.~"))
        #expect(try database.gradingCompanies() == [other])
    }

    @Test func aGradingThatIsNotInTheListIsKept() async throws {
        let (phone, tablet, ids) = try await two()
        let unknown = Grading(company: "quarry", grade: "11", number: "00000007")
        server.edit("mira", { $0.grading = ["company": "quarry", "grade": "11", "number": "00000007"] }, copy: ids[0])
        try await phone.sync()
        try phone.portfolio.change(ids, to: "reverse")
        try await phone.sync()
        let shown = ShownCopy(id: ids[0], cardID: "en/sv01-001", version: "reverse", condition: "", grading: unknown)
        let trade = try phone.portfolio.finishTrade([], taking: [shown])
        try await phone.sync()
        try phone.portfolio.undoTrade(trade)
        try await phone.sync()
        server.change { $0.epoch += 1 }
        try await phone.sync()
        try await tablet.sync()
        #expect(try phone.gradings == [ids[0]: unknown])
        #expect(server.changes().allSatisfy { $0["grading"] == nil })
        try agree(phone, tablet)
    }

    // MARK: Trades

    enum Server: CaseIterable { case takesThem, older, gone }

    @Test(arguments: Server.allCases, 0..<8)
    func aTradeOfAGradedCopyCanBeUndone(kind: Server, steps: Int) async throws {
        if kind == .older { server.change { $0.gradingCompanies = nil } }
        let (phone, tablet, ids) = try await two(2)
        let id = ids[0]
        try phone.portfolio.change([id], condition: "good")
        try phone.portfolio.change([id], grading: moss)
        // Whether the grading has been sent, and whether there is a sync between the trade and its undo.
        if steps & 1 != 0 { try await phone.sync() }
        if kind == .gone { server.change { $0.gradingCompanies = nil } }
        let cards = [TradeCard(card: card(), side: .ours, version: "normal", condition: "good", grading: moss, copy: id, place: 1),
                     TradeCard(card: card("sv01-002"), side: .theirs, version: "normal", place: 2)]
        try phone.portfolio.saveTrade(cards)
        let trade = try phone.portfolio.finishTrade(cards, taking: [ShownCopy(id: id, cardID: "en/sv01-001", version: "normal",
                                                                              condition: "good", grading: moss)])
        if steps & 2 != 0 { try await phone.sync() }
        try phone.portfolio.undoTrade(trade)
        #expect(try phone.gradings == [id: moss] && phone.conditions[id] == "good")
        #expect(try phone.portfolio.tradeCards().map(\.grading) == [nil, moss])
        if steps & 4 != 0 { try await phone.sync() }
        server.takeGradings()
        try await phone.sync()
        try await tablet.sync()
        #expect(server.gradings() == [id: moss] && server.copies("mira")[id]?.condition == "good" && server.copies("mira").count == 2)
        try agree(phone, tablet)
    }

    @Test func theComparisonKeepsAGrading() throws {
        let database = try PortfolioDatabase.inMemory()
        var cards = [TradeCard(card: card(), side: .ours, version: "normal", grading: moss, copy: "a", conditionChosen: true, place: 2),
                     TradeCard(card: card(), side: .theirs, version: "normal", place: 1)]
        try database.saveTrade(cards)
        #expect(try database.tradeCards() == cards)
        cards[0].grading = Grading(company: "cove", grade: "9")
        try database.saveTrade(cards)
        #expect(try database.tradeCards() == cards)
    }

    // MARK: The number

    @Test func theNumberIsNeverInWhatIsPrinted() throws {
        let secret = "98765432", grading = Grading(company: "moss", grade: "9", number: secret)
        let database = try PortfolioDatabase.inMemory()
        let id = try database.add(card(), version: "normal")[0]
        try database.change([id], grading: grading)
        let entries = try database.entries(), copy = entries[0].copies[0]
        let shown = ShownCopy(id: id, cardID: "en/sv01-001", version: "normal", condition: "", grading: grading)
        let trade = TradeCard(card: card(), side: .ours, version: "normal", grading: grading, copy: id, place: 1)
        try database.saveTrade([trade])
        let finished = try database.finishTrade([trade], taking: [shown])
        let change = PortfolioChange(id: "c", type: .change, copy: id, grading: GradingChange(grading), at: 1)
        let values: [Any] = [grading, Optional(grading) as Any, [grading], copy, entries, shown, trade, CopyChange.grading(grading), change,
                             GradingChange(grading), PortfolioRequest(limit: 1, changes: [change]),
                             PortfolioAnswer.Copy(id: id, card: card(), version: "normal", condition: "", grading: grading, addedAt: 1), finished]
        for value in values {
            var dumped = ""
            dump(value, to: &dumped)
            for text in [String(describing: value), String(reflecting: value), dumped] {
                #expect(!text.contains(secret), "\(type(of: value))")
            }
        }
        #expect(String(describing: grading) == "moss 9 (with a number)")
    }

    @Test func theNumberIsNotInTheErrorOfAWriteThatFails() async throws {
        let secret = "98765432", grading = Grading(company: "moss", grade: "9", number: secret)
        let database = try PortfolioDatabase.inMemory()
        let id = try database.add(card(), version: "normal")[0]
        try await database.db.write { db in
            try db.execute(sql: "CREATE TRIGGER no BEFORE UPDATE ON copy BEGIN SELECT RAISE(ABORT, 'no'); END")
            try db.execute(sql: "CREATE TRIGGER none BEFORE INSERT ON tradeCard BEGIN SELECT RAISE(ABORT, 'no'); END")
        }
        let answer = PortfolioAnswer(cursor: "1.1.~", more: false, refused: [],
                                     copies: [.init(id: id, card: card(), version: "normal", condition: "", grading: grading, addedAt: 1)], removed: [])
        var errors: [any Error] = []
        do { try database.change([id], grading: grading) } catch { errors.append(error) }
        do { try database.saveTrade([TradeCard(card: card(), side: .ours, version: "normal", grading: grading, place: 1)]) } catch { errors.append(error) }
        do { _ = try await database.save(answer, to: PortfolioRequest(limit: 1, changes: [])) } catch { errors.append(error) }
        #expect(errors.count == 3)
        for error in errors {
            for text in ["\(error)", String(reflecting: error), error.localizedDescription] { #expect(!text.contains(secret)) }
        }
    }
}
