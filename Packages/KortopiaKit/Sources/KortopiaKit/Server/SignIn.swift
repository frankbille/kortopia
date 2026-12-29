import CryptoKit
import Foundation

/// A way to sign in that the server offers.
public struct SignInProvider: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
}

public struct ServerUser: Codable, Hashable, Sendable {
    /// The server's own id. The name can change, this can't.
    public var id: String
    public var username: String
    public init(id: String, username: String) { (self.id, self.username) = (id, username) }
}

/// What signing in gives.
public struct ServerSession: Decodable, Sendable {
    public var key: String
    public var user: ServerUser
}

public enum SignInError: Error, Equatable, Sendable {
    /// The user closed the window. Nothing to say about it.
    case cancelled
    case noAnswer
    /// Something else answers there.
    case notAServer
    /// The server is made for a newer app.
    case newerServer
    /// No provider that the app can use.
    case noProviders
    /// The provider knows them, but the server has no user for them.
    case noUser
    /// A group at the provider decides who may use the server, and they aren't in it.
    case notInGroup
    case tooManyAttempts
    case failed
}

/// Signing in with a provider, in the system's own window. The app never sees a password.
///
/// The verifier is made here and never leaves the phone until the end: a code that somebody else got hold of is worth nothing without it.
/// `state` says that the answer belongs to this attempt.
public struct SignIn: Sendable {
    public static let callbackScheme = "dk.frankbille.kortopia"

    /// To open in the sign-in window.
    public let url: URL
    private let client: ServerClient
    private let verifier: String
    private let state: String

    /// The providers of a server, to choose from. Also shows whether it is one.
    public static func providers(of server: ServerAddress, transport: Transport? = nil) async throws -> [SignInProvider] {
        // Nothing but the version is known about what a newer server says.
        struct Version: Decodable { var apiVersion: Int }
        struct Info: Decodable { var providers: [SignInProvider] }
        let client = ServerClient(server: server, transport: transport ?? ServerClient.transport)
        let info: Info
        do {
            let answer = try await client.data("GET", "/server")
            let version: Version = try ServerClient.decode(answer)
            guard version.apiVersion == 1 else { throw SignInError.newerServer }
            info = try ServerClient.decode(answer)
        } catch ServerError.noAnswer {
            throw SignInError.noAnswer
        } catch let error as ServerError {
            // A server of ours that is starting or in trouble is one that doesn't answer.
            if case .refused(status: 500..., code: _) = error { throw SignInError.noAnswer }
            throw SignInError.notAServer
        }
        guard !info.providers.isEmpty else { throw SignInError.noProviders }
        return info.providers
    }

    public init(to server: ServerAddress, with provider: SignInProvider, transport: Transport? = nil) {
        client = ServerClient(server: server, transport: transport ?? ServerClient.transport)
        verifier = Self.random()
        state = Self.random()
        let challenge = Self.text(Data(SHA256.hash(data: Data(verifier.utf8))))
        url = server.url("/auth/oidc/\(ServerAddress.encoded(provider.id))/start",
                         [URLQueryItem(name: "challenge", value: challenge), URLQueryItem(name: "state", value: state)])
    }

    /// The address the window ended at, swapped for a session.
    /// - Parameter device: what the server calls this phone in its list of sessions.
    public func finish(_ callback: URL, device: String) async throws -> ServerSession {
        let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard callback.scheme == Self.callbackScheme, value("state") == state else { throw SignInError.failed }
        if let error = value("error") { throw error == "cancelled" ? SignInError.cancelled : .failed }
        guard let code = value("code") else { throw SignInError.failed }
        let name = device.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)
        let body = try JSONEncoder().encode(["code": code, "verifier": verifier, "device": name.isEmpty ? "iPhone" : String(name)])
        do {
            return try ServerClient.decode(await client.data("POST", "/auth/oidc/finish", body: body))
        } catch let error as ServerError {
            throw switch error {
            case .noAnswer: SignInError.noAnswer
            case .refused(_, "no_user"): SignInError.noUser
            case .refused(_, "not_in_group"): SignInError.notInGroup
            case .refused(429, _): SignInError.tooManyAttempts
            default: SignInError.failed
            }
        }
    }

    /// 32 bytes nobody can guess, as 43 characters.
    private static func random() -> String {
        text(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    /// Base64url without padding.
    private static func text(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
