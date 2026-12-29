import Foundation
import os

/// The server, as one user who is signed in. Made for one account and its key, and never given another's.
public final class ServerConnection: Sendable {
    /// The key gets renewed when it is this old.
    static let renewAfter: TimeInterval = 7 * 86_400

    public let account: Account
    private let client: ServerClient
    private let keys: any KeyStore
    private let key: OSAllocatedUnfairLock<SavedKey?>

    init(account: Account, keys: any KeyStore, transport: @escaping Transport) {
        self.account = account
        self.keys = keys
        client = ServerClient(server: account.server, transport: transport)
        key = OSAllocatedUnfairLock(initialState: keys.read(account.id))
    }

    func data(_ method: String = "GET", _ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        while true {
            guard let used = key.withLock({ $0?.key }) else { throw ServerError.signedOut }
            do {
                return try await client.data(method, path, query: query, body: body, key: used)
            } catch ServerError.signedOut {
                // It was renewed while this was on its way, and the old key ended when the new one was used. Not when it is still the one we have.
                if key.withLock({ $0?.key }) == used { throw ServerError.signedOut }
            }
        }
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try ServerClient.decode(await data("GET", path, query: query))
    }

    func post<T: Decodable>(_ path: String, _ body: some Encodable) async throws -> T {
        try ServerClient.decode(await data("POST", path, body: JSONEncoder().encode(body)))
    }

    /// The user has signed in again. That it is the same user has been checked: see `AccountStore.signInAgain`.
    func use(_ new: SavedKey) throws {
        try keys.save(new, for: account.id)
        key.withLock { $0 = new }
    }

    /// Once a week, a new key. The old one works until the new one is used, so nothing is lost if the answer doesn't come or can't be saved.
    func renewIfOld(now: Date = Date()) async throws {
        guard let old = key.withLock({ $0 }), now.timeIntervalSince(old.since) > Self.renewAfter else { return }
        let session: ServerSession = try await post("/auth/renew", [String: String]())
        // Somebody else's key would mix two people's cards.
        guard session.user.id == account.user.id else { throw ServerError.unreadable }
        let new = SavedKey(key: session.key, since: now)
        try key.withLock { current in
            // Not if the user has signed in again meanwhile. Saved before it is used.
            guard current == old else { return }
            try keys.save(new, for: account.id)
            current = new
        }
    }

    /// Ends the session on the server too. If there is no connection it ends by itself in time.
    func end() async { _ = try? await data("POST", "/auth/sign-out") }

    /// From now on nothing can be sent as this user.
    func forget() { key.withLock { $0 = nil } }
}
