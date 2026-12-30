import Foundation
import Testing
import os
@testable import KortopiaKit

/// Who is signed in, and that nothing of one user ever reaches another.
@Suite struct AccountTests {
    let server = PretendServer()

    private func session(_ user: String, key: String = UUID().uuidString) -> ServerSession {
        server.change { $0.keys[key] = user }
        return ServerSession(key: key, user: ServerUser(id: user, username: user))
    }

    private func exists(_ phone: Phone, _ path: String) -> Bool { FileManager.default.fileExists(atPath: phone.folder.appending(path: path).path) }
    private func restarted(_ phone: Phone) -> AccountStore { AccountStore(folder: phone.folder, keys: phone.keys, transport: server.transport) }

    /// Signing out ends the session in a task of its own.
    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<1000 where !done() { try await Task.sleep(for: .milliseconds(2)) }
        #expect(done())
    }

    /// The changes each request of the portfolio carried, and whose it was.
    private var sent: [(user: String?, copies: [String])] {
        server.change { $0.requests }.filter { $0.path == "/portfolio/sync" }.map { request in
            let body = try! JSONSerialization.jsonObject(with: request.body!) as! [String: Any]
            return (request.user, (body["changes"] as! [[String: Any]]).map { $0["copy"] as! String })
        }
    }

    @Test func staysSignedInAfterARestart() throws {
        let phone = try Phone(server)
        #expect(restarted(phone).current() == phone.connection.account)
        #expect(throws: (any Error).self) { try phone.store.signIn(session("theo"), to: server.address) }
        #expect(restarted(phone).current()?.user.id == "mira")
    }

    @Test func signingOutRemovesWhatIsTheirsAndEndsTheSession() async throws {
        let phone = try Phone(server, key: "k1")
        let account = phone.connection.account
        try phone.portfolio.add(card(), version: "normal")
        let catalog = phone.store.catalogFolder(of: server.address)
        phone.portfolio.close()
        try phone.store.signOut(phone.connection)
        #expect(phone.store.current() == nil)
        #expect(!exists(phone, "account.json") && !exists(phone, "users/\(account.id)"))
        #expect(FileManager.default.fileExists(atPath: catalog.path))
        #expect(phone.keys.read(account.id) == nil)
        try await until { server.change { $0.keys["k1"] } == nil }
        await #expect(throws: ServerError.signedOut) { try await phone.connection.data("GET", "/changes/prices") }
    }

    @Test func thePicturesAndCardsAreNotInBackups() throws {
        let phone = try Phone(server)
        let folder = phone.store.catalogFolder(of: server.address)
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func theNextUserGetsNothingOfTheOneBefore() async throws {
        let phone = try Phone(server)
        try await phone.engine.sync(.portfolio)
        try phone.portfolio.add(card(), version: "normal", count: 2)
        await phone.engine.stop()
        phone.portfolio.close()
        try phone.store.signOut(phone.connection)
        let account = try phone.store.signIn(session("theo"), to: server.address)
        let portfolio = try phone.store.portfolio(of: account)
        #expect(try portfolio.entries().isEmpty && portfolio.unsent() == 0)
        let engine = SyncEngine(server: phone.store.connection(for: account), portfolio: portfolio, catalog: phone.catalog) { _ in }
        try await engine.sync(.everything)
        // The old engine can't be made to send anything either.
        await #expect(throws: CancellationError.self) { try await phone.engine.sync(.portfolio) }
        #expect(sent.map(\.user) == ["mira", "theo"])
        #expect(sent.allSatisfy { $0.copies.isEmpty })
        #expect(server.copies("mira").isEmpty && server.copies("theo").isEmpty)
    }

    @Test func signingInAgainSendsWhatWaited() async throws {
        let phone = try Phone(server, key: "k1")
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        server.change { $0.keys = [:] }
        await #expect(throws: ServerError.signedOut) { try await phone.engine.sync(.everything) }
        #expect(try phone.portfolio.unsent() == 1)
        var again = session("mira")
        again.user.username = "Mira B."
        let account = try await phone.store.signInAgain(again, as: phone.connection)
        #expect(account.id == phone.connection.account.id && restarted(phone).current()?.user.username == "Mira B.")
        try await phone.engine.sync(.portfolio)
        #expect(Array(server.copies("mira").keys) == [id])
    }

    @Test func somebodyElseCannotSignInAgain() async throws {
        let phone = try Phone(server, key: "k1")
        let account = phone.connection.account
        try phone.portfolio.add(card(), version: "normal")
        server.change { $0.keys = [:] }
        try? await phone.engine.sync(.portfolio)
        let file = try Data(contentsOf: phone.folder.appending(path: "account.json"))
        let key = phone.keys.read(account.id)
        await #expect(throws: PortfolioError.anotherUser) { try await phone.store.signInAgain(session("theo", key: "t1"), as: phone.connection) }
        #expect(try Data(contentsOf: phone.folder.appending(path: "account.json")) == file)
        #expect(phone.keys.read(account.id) == key)
        #expect(try phone.portfolio.unsent() == 1)
        #expect(server.change { $0.keys["t1"] } == nil)
        await #expect(throws: ServerError.signedOut) { try await phone.engine.sync(.everything) }
        #expect(sent.allSatisfy { $0.user != "theo" })
        #expect(server.copies("theo").isEmpty)
    }

    private func leftovers(_ phone: Phone) throws {
        for path in ["users/earlier", "servers/another"] {
            try FileManager.default.createDirectory(at: phone.folder.appending(path: path), withIntermediateDirectories: true)
        }
        try phone.keys.save(SavedKey(key: "old", since: Date()), for: "earlier")
    }

    @Test func tidyingRemovesOnlyWhatIsLeftOfOthers() throws {
        let phone = try Phone(server)
        let account = phone.connection.account
        try phone.portfolio.add(card(), version: "normal")
        let catalog = phone.store.catalogFolder(of: server.address)
        try leftovers(phone)
        phone.store.tidy()
        #expect(!exists(phone, "users/earlier") && !exists(phone, "servers/another") && phone.keys.read("earlier") == nil)
        #expect(exists(phone, "users/\(account.id)/portfolio.sqlite") && phone.keys.read(account.id) != nil)
        #expect(FileManager.default.fileExists(atPath: catalog.path))
        #expect(try phone.portfolio.entries().count == 1)
    }

    @Test func tidyingRemovesNothingWhenItCannotBeToldWhoIsSignedIn() throws {
        let phone = try Phone(server)
        let account = phone.connection.account
        try leftovers(phone)
        try Data("{".utf8).write(to: phone.folder.appending(path: "account.json"))
        phone.store.tidy()
        #expect(exists(phone, "users/earlier") && exists(phone, "servers/another") && phone.keys.read("earlier") != nil)
        #expect(exists(phone, "users/\(account.id)/portfolio.sqlite") && phone.keys.read(account.id) != nil)
    }

    @Test func aSignInThatWasCutOffLeavesNobodySignedIn() throws {
        let phone = try Phone(server)
        let account = phone.connection.account
        phone.portfolio.close()
        // As it is just before the last step.
        try FileManager.default.removeItem(at: phone.folder.appending(path: "account.json"))
        let store = restarted(phone)
        #expect(store.current() == nil)
        store.tidy()
        #expect(!exists(phone, "users/\(account.id)") && phone.keys.read(account.id) == nil)
        #expect(try store.signIn(session("theo"), to: server.address).id != account.id)
    }

    /// As after a restore from a backup: keys aren't in them.
    @Test func withoutItsKeyThePortfolioIsStillThere() async throws {
        let phone = try Phone(server)
        try phone.portfolio.add(card(), version: "normal")
        phone.keys.delete(phone.connection.account.id)
        let store = restarted(phone)
        let account = try #require(store.current())
        let portfolio = try store.portfolio(of: account)
        let engine = SyncEngine(server: store.connection(for: account), portfolio: portfolio, catalog: phone.catalog) { _ in }
        await #expect(throws: ServerError.signedOut) { try await engine.sync(.everything) }
        #expect(try portfolio.entries().count == 1 && portfolio.unsent() == 1)
        #expect(server.paths.isEmpty)
    }

    @Test(arguments: [false, true]) func anAnswerAfterSigningOutIsNotSaved(stopped: Bool) async throws {
        let phone = try Phone(server), account = phone.connection.account
        _ = server.add("mira", card())
        server.change { $0.trouble = [.meanwhile {
            if stopped { await phone.engine.stop() }
            phone.portfolio.close()
            try phone.store.signOut(phone.connection)
        }] }
        await #expect(throws: (any Error).self) { try await phone.engine.sync(.portfolio) }
        #expect(!exists(phone, "users/\(account.id)"))
        #expect(phone.changed.withLock { $0.isEmpty })
        let next = try phone.store.signIn(session("theo"), to: server.address)
        #expect(try phone.store.portfolio(of: next).entries().isEmpty)
    }

    // MARK: The engine

    @Test func aStoppedEngineEndsAndStaysStopped() async throws {
        let phone = try Phone(server)
        server.change { $0.trouble = [.slow(.seconds(10))] }
        let run = Task { try await phone.engine.sync(.everything) }
        try await until { !server.paths.isEmpty }
        await phone.engine.stop()
        await #expect(throws: CancellationError.self) { try await run.value }
        await #expect(throws: CancellationError.self) { try await phone.engine.sync(.everything) }
        #expect(server.paths.count == 1)
    }

    @Test func askedSeveralTimesAtOnceItRunsOneAtATime() async throws {
        let phone = try Phone(server)
        server.change { $0.trouble = [.slow(.milliseconds(200))] }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 { group.addTask { try await phone.engine.sync(.everything) } }
            try await group.waitForAll()
        }
        #expect(server.change { $0.mostAtOnce } == 1)
        #expect(server.paths.count <= 10) // at most once more for those that came during the first
    }

    @Test func whatIsAskedForDuringARunIsDone() async throws {
        let phone = try Phone(server), later = OSAllocatedUnfairLock<Task<Void, any Error>?>(initialState: nil)
        server.change { $0.trouble = [.meanwhile {
            try phone.portfolio.add(card(), version: "normal")
            let task = Task { try await phone.engine.sync(.everything) }
            later.withLock { $0 = task }
            try await Task.sleep(for: .milliseconds(20))
        }] }
        try await phone.engine.sync(.portfolio)
        try await later.withLock { $0 }?.value
        #expect(server.copies("mira").count == 1)
        #expect(server.paths.contains("/changes/prices") && server.paths.contains("/changes/cards"))
        #expect(server.change { $0.mostAtOnce } == 1)
    }

    /// The portfolio is the first request, then the exchange rates, the days' values and the prices.
    @Test(arguments: [0, 1, 2, 3]) func troubleWithOneKindDoesNotKeepTheOthersBack(broken: Int) async throws {
        let phone = try Phone(server)
        try await phone.engine.sync(.portfolio) // from now on one request is all it takes
        server.deliver(cards: ["en/sv01-001": "Pineco"], prices: ["en/sv01-001": 100])
        try phone.portfolio.add(card(), version: "normal")
        server.change { $0.trouble = Array(repeating: .slow(.zero), count: broken) + [.status(503, "busy")] }
        await #expect(throws: ServerError.refused(status: 503, code: "busy")) { try await phone.engine.sync(.everything) }
        #expect(phone.catalog.card("en/sv01-001") != nil)
        #expect(server.copies("mira").count == (broken == 0 ? 0 : 1))
        #expect(phone.catalog.prices(["en/sv01-001"]).count == (broken == 3 ? 0 : 1))
    }
}
