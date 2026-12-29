import Foundation
import Testing
import os
@testable import KortopiaKit

func response(_ status: Int, _ body: String = "", to request: URLRequest) -> (Data, URLResponse) {
    (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
}

@Suite struct ServerAddressTests {
    @Test(arguments: [
        ("cards.example.org", "https://cards.example.org"),
        ("  HTTPS://Cards.Example.ORG///\n", "https://cards.example.org"),
        ("http://cards.example.org", "https://cards.example.org"),
        ("HTTP://cards.example.org:8443/kortopia/", "https://cards.example.org:8443/kortopia"),
        ("https://cards.example.org/backoffice/users?page=2#top", "https://cards.example.org"),
        ("cards.example.org/kortopia/api/v1/server", "https://cards.example.org/kortopia"),
        ("localhost:8080", "https://localhost:8080"),
        ("192.168.1.20", "https://192.168.1.20"),
        ("[::1]:8080", "https://[::1]:8080"),
    ]) func whatSomebodyTypes(typed: String, address: String) {
        #expect(ServerAddress(typed)?.text == address)
    }

    @Test(arguments: ["", "   ", "cards", "https://", "cards .example.org", "me@cards.example.org", "https://me:secret@cards.example.org", ".example.org",
                      "cards.example.org.", "cards.example.org:port", "ftp://cards.example.org", "/backoffice"])
    func whatCannotBeAnAddress(typed: String) {
        #expect(ServerAddress(typed) == nil)
    }

    @Test func isShownWithoutTheScheme() {
        #expect(ServerAddress("http://cards.example.org/kortopia")?.name == "cards.example.org/kortopia")
    }

    @Test func idsAreEncodedInAddresses() {
        let server = ServerAddress("cards.example.org/kortopia")!
        #expect(server.url("/cards/en/\(ServerAddress.encoded("odd-%3F"))").absoluteString == "https://cards.example.org/kortopia/api/v1/cards/en/odd-%253F")
        #expect(ServerAddress.encoded("a b/c?d#e+f") == "a%20b%2Fc%3Fd%23e%2Bf")
        #expect(server.url("/x", [URLQueryItem(name: "cursor", value: "a+b c&d")]).query(percentEncoded: true) == "cursor=a%2Bb%20c%26d")
    }
}

@Suite struct ServerClientTests {
    let server = ServerAddress("cards.example.org")!

    private func error(_ status: Int, _ body: String) async -> ServerError? {
        let client = ServerClient(server: server) { response(status, body, to: $0) }
        do { _ = try await client.data("GET", "/x"); return nil } catch { return error as? ServerError }
    }

    @Test(arguments: [
        (401, #"{"code": "not_signed_in"}"#, ServerError.signedOut),
        (401, "<html>", .refused(status: 401, code: nil)),
        (410, #"{"code": "cursor_expired"}"#, .startOver),
        (503, #"{"code": "busy"}"#, .refused(status: 503, code: "busy")),
        (502, "<html>", .refused(status: 502, code: nil)),
        (302, "", .refused(status: 302, code: nil)),
    ]) func refusals(status: Int, body: String, expected: ServerError) async {
        #expect(await error(status, body) == expected)
    }

    @Test func noAnswerAndCancelling() async {
        let offline = ServerClient(server: server) { _ in throw URLError(.timedOut) }
        await #expect(throws: ServerError.noAnswer) { try await offline.data("GET", "/x") }
        let cancelled = ServerClient(server: server) { _ in throw URLError(.cancelled) }
        await #expect(throws: CancellationError.self) { try await cancelled.data("GET", "/x") }
    }

    @Test func aPageThatIsNotTheServersIsUnreadable() {
        #expect(throws: ServerError.unreadable) { try ServerClient.decode(Data("<html>".utf8)) as ServerUser }
    }

    @Test func theKeyAndTheTypeGoWithTheRequest() async throws {
        let client = ServerClient(server: server) { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.httpMethod == "POST")
            return response(204, to: request)
        }
        _ = try await client.data("POST", "/x", body: Data("{}".utf8), key: "secret")
    }
}

/// Reads what it was given and can't save anything.
private struct BrokenKeys: KeyStore {
    struct Full: Error {}
    let key: SavedKey
    func read(_ account: String) -> SavedKey? { key }
    func save(_ key: SavedKey, for account: String) throws { throw Full() }
    func delete(_ account: String) {}
    func deleteAll(except account: String?) {}
}

@Suite struct ServerConnectionTests {
    let server = PretendServer()
    let keys = KeysInMemory()
    let old = SavedKey(key: "k1", since: Date(timeIntervalSinceNow: -8 * 86_400))
    let new = SavedKey(key: "k2", since: Date())

    init() throws {
        try keys.save(old, for: "a")
        server.change { $0.keys = ["k1": "mira", "k2": "mira"] }
    }

    private func connection(_ store: (any KeyStore)? = nil) -> ServerConnection {
        ServerConnection(account: Account(id: "a", server: server.address, user: ServerUser(id: "mira", username: "mira")),
                         keys: store ?? keys, transport: server.transport)
    }

    private func ask(_ connection: ServerConnection) async throws { _ = try await connection.data("GET", "/changes/prices") }

    @Test func aRequestWithTheKeyThatWasJustRenewedIsSentAgain() async throws {
        let connection = connection()
        server.change { [new] in $0.keys["k1"] = nil; $0.trouble = [.meanwhile { try connection.use(new) }] }
        try await ask(connection)
        #expect(server.change { $0.requests.map(\.user) } == [nil, "mira"])
    }

    @Test func anEndedSessionIsSignedOut() async {
        server.change { $0.keys = [:] }
        await #expect(throws: ServerError.signedOut) { try await ask(connection()) }
        #expect(server.paths.count == 1)
        #expect(keys.read("a") == old) // nothing is thrown away
    }

    @Test func withoutAKeyNothingIsSent() async {
        let connection = connection()
        connection.forget()
        await #expect(throws: ServerError.signedOut) { try await ask(connection) }
        keys.delete("a")
        await #expect(throws: ServerError.signedOut) { try await ask(self.connection()) }
        #expect(server.paths.isEmpty)
    }

    @Test func aKeyIsRenewedAfterAWeek() async throws {
        let connection = connection()
        try await connection.renewIfOld(now: old.since + 6 * 86_400)
        #expect(server.paths.isEmpty)
        let now = old.since + 8 * 86_400
        try await connection.renewIfOld(now: now)
        #expect(keys.read("a") == SavedKey(key: "renewed-1", since: now))
        server.change { $0.keys["k1"] = nil }
        try await ask(connection)
        try await connection.renewIfOld(now: now)
        #expect(server.paths == ["/auth/renew", "/changes/prices"])
    }

    @Test func theOldKeyStaysWhenTheAnswerIsLost() async throws {
        let connection = connection()
        server.change { $0.trouble = [.loseAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await connection.renewIfOld() }
        #expect(keys.read("a") == old)
        server.change { $0.keys["renewed-1"] = nil }
        try await ask(connection)
    }

    @Test func aKeyThatCannotBeSavedIsNotUsed() async throws {
        let connection = connection(BrokenKeys(key: old))
        await #expect(throws: BrokenKeys.Full.self) { try await connection.renewIfOld() }
        server.change { $0.keys["renewed-1"] = nil }
        try await ask(connection)
    }

    @Test func aRenewalDoesNotReplaceTheKeyOfSigningInAgain() async throws {
        let connection = connection()
        server.change { [new] in $0.trouble = [.meanwhile { try connection.use(new) }] }
        try await connection.renewIfOld()
        #expect(keys.read("a") == new)
        server.change { $0.keys["renewed-1"] = nil; $0.keys["k1"] = nil }
        try await ask(connection)
    }

    @Test func aRenewalForAnotherUserIsRefused() async throws {
        server.change { $0.keys["k1"] = "theo" }
        await #expect(throws: ServerError.unreadable) { try await connection().renewIfOld() }
        #expect(keys.read("a") == old)
    }
}
