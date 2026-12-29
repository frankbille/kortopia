import Foundation
import Testing
@testable import KortopiaKit

/// Rare ways in which something could be lost that are easy to bring back.
@Suite struct NothingIsLostTests {
    let server = PretendServer()

    private func session(_ user: String, key: String = UUID().uuidString) -> ServerSession {
        server.change { $0.keys[key] = user }
        return ServerSession(key: key, user: ServerUser(id: user, username: user))
    }

    /// Signing out says "They are still on the server" when `unsent` is 0.
    @Test func afterARestoreTheWarningBeforeSigningOutKnowsWhatTheServerLost() async throws {
        let phone = try Phone(server)
        try await phone.engine.sync(.portfolio)
        let backup = server.change { $0.users }
        try phone.portfolio.add(card(), version: "normal", count: 3)
        try await phone.engine.sync(.portfolio)
        server.change { $0.users = backup; $0.epoch += 1 }
        // The phone hears "start over", and then the connection goes.
        server.change { $0.trouble = [.slow(.zero), .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await phone.engine.sync(.portfolio) }
        #expect(server.copies("mira").isEmpty)
        #expect(try phone.portfolio.entries().first?.quantity == 3)
        #expect(try phone.portfolio.unsent() == 3) // what the alert goes by
    }

    /// Signing in again was on its way when the user signed out.
    @Test func signingInAgainAfterSigningOutDoesNotBringTheUserBack() async throws {
        let phone = try Phone(server, key: "k1")
        server.change { $0.trouble = [.slow(.milliseconds(500))] } // the request that ends the old session
        phone.portfolio.close()
        try phone.store.signOut(phone.connection)
        _ = try? await phone.store.signInAgain(session("mira"), as: phone.connection)
        #expect(phone.store.current() == nil)
        // The next one on a shared iPad.
        #expect(throws: Never.self) { try phone.store.signIn(session("theo"), to: server.address) }
    }

    /// `account.json` can't be read, and the same user signs in.
    @Test func whatWaitsSurvivesAnUnreadableAccountFile() async throws {
        let phone = try Phone(server)
        try phone.portfolio.add(card(), version: "normal", count: 3)
        phone.portfolio.close()
        try Data("{".utf8).write(to: phone.folder.appending(path: "account.json"))
        let store = AccountStore(folder: phone.folder, keys: phone.keys, transport: server.transport)
        #expect(store.current() == nil)
        store.tidy() // it can't tell, so it keeps everything
        _ = try? store.signIn(session("mira"), to: server.address)
        store.tidy()
        #expect(FileManager.default.fileExists(atPath: phone.folder.appending(path: "users/\(phone.connection.account.id)/portfolio.sqlite").path))
    }

    /// Two devices and a server that was put back to before the copy was added.
    @Test func aWaitingVersionSurvivesThatAnotherDeviceAddsTheCopyFirst() async throws {
        let phone = try Phone(server), tablet = try Phone(server)
        for device in [phone, tablet] { try await device.engine.sync(.portfolio) }
        let backup = server.change { $0.users }
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        for device in [phone, tablet] { try await device.engine.sync(.portfolio) }
        try phone.portfolio.change([id], to: "holo") // never sent
        server.change { $0.users = backup; $0.epoch += 1 }
        server.change { $0.trouble = [.slow(.zero), .slow(.zero), .noAnswer] } // 410, everything, the "add"
        await #expect(throws: ServerError.noAnswer) { try await phone.engine.sync(.portfolio) }
        #expect(try phone.copies == [id: "holo"])
        try await tablet.engine.sync(.portfolio)
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira")[id]?.version == "holo")
        #expect(try phone.copies == [id: "holo"])
    }
}
