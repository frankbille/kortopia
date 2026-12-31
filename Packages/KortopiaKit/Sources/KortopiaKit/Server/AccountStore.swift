import CryptoKit
import Foundation

/// Who is signed in on this phone, and where.
public struct Account: Codable, Hashable, Sendable {
    /// Of our own making, new each time somebody signs in: their folder and their key in the keychain have it as their name.
    public let id: String
    public let server: ServerAddress
    public internal(set) var user: ServerUser

    public init(id: String, server: ServerAddress, user: ServerUser) { (self.id, self.server, self.user) = (id, server, user) }
}

/// The account on this phone, its files and its key.
///
///     account.json                    who is signed in. Written last and removed first: without it nobody is
///     users/<account id>/             their portfolio
///     servers/<hash of the address>/  cards, prices, pictures and fingerprints. Not in backups, as the server has them
public final class AccountStore: Sendable {
    private let folder: URL
    private let keys: any KeyStore
    private let transport: Transport
    /// Tidying up must not meet somebody who is signing in.
    private let lock = NSRecursiveLock()

    public convenience init(folder: URL) { self.init(folder: folder, keys: Keychain(), transport: ServerClient.transport) }

    init(folder: URL, keys: any KeyStore, transport: @escaping Transport) {
        self.folder = folder
        self.keys = keys
        self.transport = transport
    }

    private var file: URL { folder.appending(path: "account.json") }
    private var users: URL { folder.appending(path: "users") }
    private var servers: URL { folder.appending(path: "servers") }

    /// Who is signed in, from when the app was last open. The session may have ended since; that shows when the server is asked.
    public func current() -> Account? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Account.self, from: data)
    }

    public func connection(for account: Account) -> ServerConnection { ServerConnection(account: account, keys: keys, transport: transport) }

    public func portfolio(of account: Account) throws -> PortfolioDatabase {
        try PortfolioDatabase(url: users.appending(path: "\(account.id)/portfolio.sqlite"), owner: account.user.id)
    }

    /// Their own profile picture. It is among what is theirs, so it goes when they sign out.
    public func picture(of connection: ServerConnection) -> UserPictureStore {
        UserPictureStore(folder: users.appending(path: "\(connection.account.id)/picture"), server: connection)
    }

    /// For what the user has said about sending the results of scans, and how far that has come. Among what is theirs too, but not in backups: a
    /// yes is for this device.
    public func scansFolder(of account: Account) -> URL { Self.withoutBackup(users.appending(path: "\(account.id)/scans")) }

    /// Cards, prices and pictures from this server.
    public func catalogFolder(of server: ServerAddress) -> URL { Self.withoutBackup(servers.appending(path: Self.name(server))) }

    /// Makes the folder, for what can be fetched again.
    static func withoutBackup(_ folder: URL) -> URL {
        var url = folder
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    /// Somebody new on this phone. The last step is what makes them signed in: cut off before that, nobody is.
    public func signIn(_ session: ServerSession, to server: ServerAddress) throws -> Account {
        lock.lock()
        defer { lock.unlock() }
        guard current() == nil else { throw CocoaError(.fileWriteFileExists) }
        // The file is there but can't be read: what this user has here may hold something that was never sent.
        let left = FileManager.default.fileExists(atPath: file.path) ? folder(ownedBy: session.user) : nil
        let account = Account(id: left ?? UUID().uuidString.lowercased(), server: server, user: session.user)
        try portfolio(of: account).close()
        try keys.save(SavedKey(key: session.key, since: Date()), for: account.id)
        try write(account)
        return account
    }

    /// After the session ended. Only the same user on the same server gets on with the data that is here: anybody else throws
    /// `PortfolioError.anotherUser`, nothing is changed, and their session is ended again.
    public func signInAgain(_ session: ServerSession, as connection: ServerConnection) async throws -> Account {
        var account = connection.account
        guard session.user.id == account.user.id else {
            await end(session, on: account.server)
            throw PortfolioError.anotherUser
        }
        account.user = session.user // they may have another name now
        do {
            try goOn(session, account, connection)
        } catch {
            await end(session, on: account.server)
            throw error
        }
        return account
    }

    private func goOn(_ session: ServerSession, _ account: Account, _ connection: ServerConnection) throws {
        lock.lock()
        defer { lock.unlock() }
        // They may have signed out while this was on its way.
        guard current()?.id == account.id else { throw ServerError.signedOut }
        try connection.use(SavedKey(key: session.key, since: Date()))
        try write(account)
    }

    /// The name of the folder with this user's portfolio.
    private func folder(ownedBy user: ServerUser) -> String? {
        ((try? FileManager.default.contentsOfDirectory(atPath: users.path)) ?? []).first { name in
            let url = users.appending(path: "\(name)/portfolio.sqlite")
            guard FileManager.default.fileExists(atPath: url.path), let database = try? PortfolioDatabase(url: url, owner: user.id) else { return false }
            database.close()
            return true
        }
    }

    /// Ends a session that isn't going to be used.
    public func end(_ session: ServerSession, on server: ServerAddress) async {
        _ = try? await ServerClient(server: server, transport: transport).data("POST", "/auth/sign-out", key: session.key)
    }

    /// Removes the user's portfolio, queue and key from the phone. The cards and prices stay for whoever signs in next.
    /// Throws, and then they are still signed in, only if the first step fails.
    public func signOut(_ connection: ServerConnection) throws {
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.removeItem(at: file)
        let account = connection.account
        let key = connection.forget()
        keys.delete(account.id)
        // On the server too. If it doesn't answer, the session ends by itself in time.
        if let key { Task { [self] in await end(ServerSession(key: key, user: account.user), on: account.server) } }
        try? FileManager.default.removeItem(at: users.appending(path: account.id))
    }

    /// What is left of others: an earlier sign-out that was cut off, a deleted app's keys, and other servers' cards. Not when it can't be
    /// told who is signed in.
    public func tidy() {
        lock.lock()
        defer { lock.unlock() }
        let account = current()
        let files = FileManager.default
        guard account != nil || !files.fileExists(atPath: file.path) else { return }
        keys.deleteAll(except: account?.id)
        for name in (try? files.contentsOfDirectory(atPath: users.path)) ?? [] where name != account?.id {
            try? files.removeItem(at: users.appending(path: name))
        }
        guard let account else { return }
        for name in (try? files.contentsOfDirectory(atPath: servers.path)) ?? [] where name != Self.name(account.server) {
            try? files.removeItem(at: servers.appending(path: name))
        }
    }

    private func write(_ account: Account) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(account).write(to: file, options: .atomic)
    }

    private static func name(_ server: ServerAddress) -> String {
        SHA256.hash(data: Data(server.text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
