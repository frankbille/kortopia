import Foundation
import os

/// The server, as one user who is signed in. Made for one account and its key, and never given another's.
public final class ServerConnection: Sendable {
    /// The key gets renewed when it is this old.
    static let renewAfter: TimeInterval = 7 * 86_400

    public let account: Account
    private let client: ServerClient
    private let keys: any KeyStore
    private let state = OSAllocatedUnfairLock(initialState: (key: SavedKey?.none, forgotten: false))

    init(account: Account, keys: any KeyStore, transport: @escaping Transport) {
        self.account = account
        self.keys = keys
        client = ServerClient(server: account.server, transport: transport)
    }

    /// Read from the keychain when it is first needed, not while the app is opening. Again if it wasn't there, which can be for a moment only.
    private func current() -> SavedKey? {
        state.withLock { state in
            if state.key == nil, !state.forgotten { state.key = keys.read(account.id) }
            return state.key
        }
    }

    func data(_ method: String = "GET", _ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        try await withKey { try await client.data(method, path, query: query, body: body, key: $0) }
    }

    /// Nil when what the tag was given with is still what the server has: see `ServerClient.answer`.
    func answer(_ path: String, unless tag: String?) async throws -> (data: Data, tag: String?)? {
        try await withKey { try await client.answer("GET", path, key: $0, unless: tag) }
    }

    private func withKey<T>(_ send: (String) async throws -> T) async throws -> T {
        while true {
            guard let used = current()?.key else { throw ServerError.signedOut }
            do {
                return try await send(used)
            } catch ServerError.signedOut {
                // It was renewed while this was on its way, and the old key ended when the new one was used. Not when it is still the one we have.
                if current()?.key == used { throw ServerError.signedOut }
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
        try state.withLock { state in
            guard !state.forgotten else { throw ServerError.signedOut }
            try keys.save(new, for: account.id)
            state.key = new
        }
    }

    /// Once a week, a new key. The old one works until the new one is used, so nothing is lost if the answer doesn't come or can't be saved.
    func renewIfOld(now: Date = Date()) async throws {
        guard let old = current(), now.timeIntervalSince(old.since) > Self.renewAfter else { return }
        let session: ServerSession = try await post("/auth/renew", [String: String]())
        // Somebody else's key would mix two people's cards.
        guard session.user.id == account.user.id else { throw ServerError.unreadable }
        let new = SavedKey(key: session.key, since: now)
        try state.withLock { state in
            // Not if the user has signed in again or out meanwhile. Saved before it is used.
            guard state.key == old else { return }
            try keys.save(new, for: account.id)
            state.key = new
        }
    }

    /// From now on nothing can be sent as this user. Gives the key, to end the session with.
    @discardableResult
    func forget() -> String? {
        let key = current()?.key
        state.withLock { $0 = (nil, true) }
        return key
    }
}
