import Foundation
import KortopiaKit
import Synchronization
import Testing
@testable import AppLogic

/// Answers as a server would, and remembers what it was asked.
private nonisolated final class PretendServer: Sendable {
    struct Answer: Sendable {
        var status = 200
        var body: String
    }

    static let providers = Answer(body: #"{"apiVersion": 1, "providers": [{"id": "authentik", "name": "Authentik"}]}"#)
    static let session = Answer(body: #"{"key": "secret", "user": {"id": "u1", "username": "kid"}}"#)

    private let requests = Mutex<[URLRequest]>([])
    /// Nil: no answer at all.
    private let info: Answer?
    private let finishing: Answer
    /// When set, requests arrive here and wait.
    private let held: Mailbox<AsyncStream<Void>.Continuation>?

    init(_ info: Answer? = providers, finishing: Answer = session, held: Mailbox<AsyncStream<Void>.Continuation>? = nil) {
        (self.info, self.finishing, self.held) = (info, finishing, held)
    }

    var asked: [URLRequest] { requests.withLock { $0 } }

    var transport: Transport {
        { [self] request in
            requests.withLock { $0.append(request) }
            if let held {
                let (stream, release) = AsyncStream<Void>.makeStream()
                held.put(release)
                for await _ in stream {}
            }
            guard let answer = request.url!.path.hasSuffix("/server") ? info : finishing else { throw URLError(.cannotConnectToHost) }
            return (Data(answer.body.utf8), HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: nil)!)
        }
    }
}

/// What was given to be saved.
private final class Saved {
    var sessions: [(key: String, user: String, server: ServerAddress)] = []
}

private nonisolated func query(_ url: URL, _ name: String) -> String? {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
}

/// The address the window ends at.
private nonisolated func callback(_ query: String) -> URL { URL(string: "dk.frankbille.kortopia:/signed-in?\(query)")! }

/// Signs in at the provider, and comes back with the state it was given.
private nonisolated func approve(_ start: URL) -> URL { callback("code=abc&state=\(query(start, "state")!)") }

private func model(_ server: PretendServer, address: String = "cards.example.org", again: Account? = nil, saved: Saved = Saved(),
                   failing: (any Error)? = nil) -> SignInModel {
    SignInModel(address: address, again: again, device: "Test phone", transport: server.transport) { session, address in
        if let failing { throw failing }
        saved.sessions.append((session.key, session.user.id, address))
    }
}

private let authentik = SignInProvider(id: "authentik", name: "Authentik")
private let home = ServerAddress("cards.example.org")!
private let account = Account(id: "a", server: home, user: ServerUser(id: "u1", username: "kid"))

@Suite(.timeLimit(.minutes(1)))
struct SignInModelTests {
    @Test(arguments: ["", "  ", "not an address", "nodots", "me@example.org"])
    func notAnAddress(typed: String) async {
        let server = PretendServer(), signIn = model(server, address: typed)
        await signIn.connect()
        #expect(signIn.trouble == .notAnAddress && signIn.step == .address && !signIn.busy)
        #expect(server.asked.isEmpty)
        signIn.typed = "cards.example.org"
        #expect(signIn.trouble == nil)
    }

    @Test(arguments: [(PretendServer.Answer(status: 404, body: "<html>"), SignInError.notAServer),
                      (PretendServer.Answer(body: "<html>"), .notAServer),
                      (PretendServer.Answer(status: 503, body: ""), .noAnswer),
                      (PretendServer.Answer(body: #"{"apiVersion": 2, "providers": []}"#), .newerServer),
                      (PretendServer.Answer(body: #"{"apiVersion": 1, "providers": []}"#), .noProviders)])
    private func aServerThatCannotBeUsed(answer: PretendServer.Answer, error: SignInError) async {
        let signIn = model(PretendServer(answer))
        await signIn.connect()
        #expect(signIn.trouble == .signIn(error) && signIn.step == .address && !signIn.busy)
    }

    @Test func noAnswer() async {
        let signIn = model(PretendServer(nil))
        await signIn.connect()
        #expect(signIn.trouble == .signIn(.noAnswer))
    }

    @Test func theWholeWayThrough() async throws {
        let server = PretendServer(), saved = Saved(), signIn = model(server, address: " https://Cards.example.org/ ", saved: saved)
        await signIn.connect()
        #expect(signIn.step == .providers(home, [authentik]))
        #expect(signIn.trouble == nil && !signIn.finished)
        var opened: [URL] = []
        await signIn.signIn(with: authentik) { url in
            opened.append(url)
            #expect(signIn.busy)
            return approve(url)
        }
        #expect(signIn.finished && !signIn.busy && signIn.trouble == nil)
        let start = try #require(opened.first)
        #expect(start.absoluteString.hasPrefix("https://cards.example.org/api/v1/auth/oidc/authentik/start?"))
        #expect(query(start, "challenge") != nil && query(start, "state") != nil)
        let finish = try #require(server.asked.last)
        #expect(finish.httpMethod == "POST" && finish.url?.path == "/api/v1/auth/oidc/finish")
        let body = try JSONDecoder().decode([String: String].self, from: try #require(finish.httpBody))
        #expect(body["code"] == "abc" && body["device"] == "Test phone" && body["verifier"]?.count == 43)
        #expect(saved.sessions.map(\.key) == ["secret"] && saved.sessions.map(\.user) == ["u1"])
        #expect(saved.sessions.map(\.server) == [home])
    }

    /// Connected, and then signing in ends as told.
    private func signingIn(_ server: PretendServer = PretendServer(), saved: Saved = Saved(), failing: (any Error)? = nil,
                           window: (URL) async throws -> URL = { approve($0) }) async -> SignInModel {
        let signIn = model(server, saved: saved, failing: failing)
        await signIn.connect()
        await signIn.signIn(with: authentik, window: window)
        #expect(!signIn.busy)
        return signIn
    }

    @Test func anAnswerToAnotherAttempt() async {
        let server = PretendServer(), saved = Saved()
        let signIn = await signingIn(server, saved: saved) { _ in callback("code=abc&state=another") }
        #expect(signIn.trouble == .signIn(.failed) && !signIn.finished)
        #expect(server.asked.count == 1 && saved.sessions.isEmpty) // the code is not used
    }

    @Test func closingTheWindowSaysNothing() async {
        for window: (URL) async throws -> URL in [
            { _ in throw SignInError.cancelled },
            { _ in throw CancellationError() },
            { callback("error=cancelled&state=\(query($0, "state")!)") },
        ] {
            let signIn = await signingIn(window: window)
            #expect(signIn.trouble == nil && !signIn.finished)
            #expect(signIn.step == .providers(home, [authentik])) // to try again
        }
    }

    @Test(arguments: [(403, "no_user", SignInError.noUser), (403, "not_in_group", .notInGroup), (429, "slow_down", .tooManyAttempts),
                      (400, "bad_code", .failed)])
    func theServerSaysNo(status: Int, code: String, error: SignInError) async {
        let server = PretendServer(finishing: .init(status: status, body: #"{"code": "\#(code)"}"#)), saved = Saved()
        let signIn = await signingIn(server, saved: saved)
        #expect(signIn.trouble == .signIn(error) && !signIn.finished && saved.sessions.isEmpty)
    }

    @Test func somebodyElseSignedIn() async {
        let signIn = await signingIn(failing: PortfolioError.anotherUser)
        #expect(signIn.trouble == .anotherUser && !signIn.finished)
    }

    /// The server was set up again: the name is the same, the user isn't, and only the phone has the cards.
    @Test func aNewUserOfTheSameName() async {
        let kid = Account(id: "a", server: home, user: ServerUser(id: "an older id", username: "kid"))
        for (again, trouble) in [(kid, SignInModel.Trouble.newUserSameName),
                                 (Account(id: "a", server: home, user: ServerUser(id: "1", username: "theo")), .anotherUser)] {
            let signIn = model(PretendServer(), again: again, failing: PortfolioError.anotherUser)
            await signIn.connect()
            await signIn.signIn(with: authentik) { approve($0) }
            #expect(signIn.trouble == trouble && !signIn.finished)
        }
    }

    @Test func couldNotBeSaved() async {
        let signIn = await signingIn(failing: CocoaError(.fileWriteOutOfSpace))
        #expect(signIn.trouble == .notSaved && !signIn.finished)
    }

    @Test func anotherAddressCanBeTyped() async {
        let signIn = await signingIn(failing: CocoaError(.fileWriteOutOfSpace))
        signIn.changeAddress()
        #expect(signIn.step == .address && signIn.trouble == nil && signIn.typed == "cards.example.org")
    }

    @Test func signingInAgainKeepsTheServer() async {
        let server = PretendServer(), saved = Saved(), signIn = model(server, address: "other.example.org", again: account, saved: saved)
        #expect(signIn.typed == "cards.example.org" && signIn.again == account)
        signIn.typed = "other.example.org"
        await signIn.connect()
        #expect(signIn.step == .providers(home, [authentik]))
        #expect(server.asked.map { $0.url?.host } == ["cards.example.org"])
        signIn.changeAddress()
        #expect(signIn.step == .providers(home, [authentik]))
        await signIn.signIn(with: authentik) { approve($0) }
        #expect(signIn.finished && saved.sessions.map(\.server) == [home])
    }

    @Test func aSecondTapWhileConnectingDoesNothing() async {
        let held = Mailbox<AsyncStream<Void>.Continuation>(), server = PretendServer(held: held), signIn = model(server)
        let first = Task { await signIn.connect() }
        let release = await held.take()
        #expect(signIn.busy)
        await signIn.connect()
        #expect(signIn.busy && server.asked.count == 1)
        release.finish()
        await first.value
        #expect(!signIn.busy && signIn.step == .providers(home, [authentik]))
    }

    @Test func aSecondTapWhileSigningInDoesNothing() async {
        let signIn = model(PretendServer())
        await signIn.connect()
        var windows = 0
        await signIn.signIn(with: authentik) { url in
            windows += 1
            await signIn.signIn(with: authentik) { url in
                windows += 1
                return approve(url)
            }
            signIn.changeAddress()
            await signIn.connect()
            #expect(signIn.busy && signIn.step == .providers(home, [authentik]))
            return approve(url)
        }
        #expect(windows == 1 && signIn.finished)
    }

    @Test func noSigningInBeforeConnecting() async {
        let signIn = model(PretendServer())
        await signIn.signIn(with: authentik) { url in
            Issue.record("no window")
            return url
        }
        #expect(!signIn.finished && signIn.step == .address)
    }
}
