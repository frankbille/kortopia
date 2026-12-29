import Foundation
import KortopiaKit
import Observation

/// Signing in, step by step: the server's address, and then one of the ways it offers. Also used when a session has ended: then the
/// server is known, and it has to be the same user.
@Observable
final class SignInModel: Hashable {
    enum Step: Equatable {
        case address
        case providers(ServerAddress, [SignInProvider])
    }

    enum Trouble: Equatable {
        case notAnAddress
        case signIn(SignInError)
        /// Somebody else signed in than the one whose cards are on the phone.
        case anotherUser
        /// The same name, but another user to the server: it was set up again, or forgot the user.
        case newUserSameName
        case notSaved
    }

    private(set) var step = Step.address
    private(set) var busy = false
    private(set) var trouble: Trouble?
    /// Signed in.
    private(set) var finished = false
    var typed: String { didSet { if typed != oldValue { trouble = nil } } }
    /// Set when it is about signing in again.
    let again: Account?

    @ObservationIgnored private let transport: Transport?
    @ObservationIgnored private let device: String
    @ObservationIgnored private let finish: (ServerSession, ServerAddress) async throws -> Void

    /// - Parameters:
    ///   - address: what was used last on this phone.
    ///   - device: what the server calls this phone.
    ///   - finish: saves the session. Throws `PortfolioError.anotherUser` if it isn't for the user whose cards are here.
    init(address: String = "", again: Account? = nil, device: String, transport: Transport? = nil,
         finish: @escaping (ServerSession, ServerAddress) async throws -> Void) {
        typed = again?.server.name ?? address
        self.again = again
        self.device = device
        self.transport = transport
        self.finish = finish
    }

    nonisolated static func == (a: SignInModel, b: SignInModel) -> Bool { a === b }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// Asks the server how one signs in to it.
    func connect() async {
        guard !busy else { return }
        guard let server = again?.server ?? ServerAddress(typed) else { return trouble = .notAnAddress }
        await work {
            let providers = try await SignIn.providers(of: server, transport: transport)
            step = .providers(server, providers)
        }
    }

    func changeAddress() {
        guard !busy, again == nil else { return }
        step = .address
        trouble = nil
    }

    /// - Parameter window: shows the address in the system's sign-in window, and gives the address it ended at.
    func signIn(with provider: SignInProvider, window: (URL) async throws -> URL) async {
        guard !busy, case .providers(let server, _) = step else { return }
        await work {
            let attempt = SignIn(to: server, with: provider, transport: transport)
            let session = try await attempt.finish(try await window(attempt.url), device: device)
            do { try await finish(session, server) } catch PortfolioError.anotherUser where session.user.username == again?.user.username {
                throw ForgottenUser()
            }
            finished = true
        }
    }

    private struct ForgottenUser: Error {}

    private func work(_ body: () async throws -> Void) async {
        busy = true
        trouble = nil
        do {
            try await body()
        } catch SignInError.cancelled {
        } catch is CancellationError {
        } catch let error as SignInError {
            trouble = .signIn(error)
        } catch is ForgottenUser {
            trouble = .newUserSameName
        } catch PortfolioError.anotherUser {
            trouble = .anotherUser
        } catch {
            trouble = .notSaved
        }
        busy = false
    }
}
