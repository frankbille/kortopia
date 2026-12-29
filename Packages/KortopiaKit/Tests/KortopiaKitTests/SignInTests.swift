import CryptoKit
import Foundation
import Testing
import os
@testable import KortopiaKit

/// A server that answers the same to everything, and remembers what it was asked.
private final class Door: Sendable {
    let requests = OSAllocatedUnfairLock(initialState: [URLRequest]())
    let status: Int, body: String

    init(_ status: Int = 200, _ body: String = #"{"key": "k", "expiresAt": 1, "user": {"id": "u1", "username": "mira"}}"#) {
        (self.status, self.body) = (status, body)
    }

    var transport: Transport {
        { request in
            self.requests.withLock { $0.append(request) }
            if self.status == 0 { throw URLError(.cannotFindHost) }
            return response(self.status, self.body, to: request)
        }
    }

    var sent: [String: String] {
        get throws { try JSONDecoder().decode([String: String].self, from: requests.withLock { $0.last!.httpBody! }) }
    }
}

private let address = ServerAddress("cards.example.org")!
private let provider = SignInProvider(id: "main", name: "Family")

private func query(_ url: URL, _ name: String) -> String {
    URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == name }!.value!
}

private func callback(_ attempt: SignIn, _ rest: String = "code=c1", state: String? = nil, scheme: String = "dk.frankbille.kortopia") -> URL {
    URL(string: "\(scheme):/signed-in?\(rest)&state=\(state ?? query(attempt.url, "state"))")!
}

@Suite struct SignInTests {
    @Test func theProvidersOfAServer() async throws {
        let door = Door(200, #"{"apiVersion": 1, "providers": [{"id": "main", "name": "Family", "icon": "x"}], "version": "1.0"}"#)
        #expect(try await SignIn.providers(of: address, transport: door.transport) == [provider])
        #expect(door.requests.withLock { $0.map(\.url!.absoluteString) } == ["https://cards.example.org/api/v1/server"])
    }

    @Test(arguments: [
        (0, "", SignInError.noAnswer),
        (503, "<html>", .noAnswer),
        (500, #"{"code": "broken"}"#, .noAnswer),
        (404, "<html>", .notAServer),
        (401, #"{"code": "not_signed_in"}"#, .notAServer),
        (200, "<html>", .notAServer),
        (200, #"{"apiVersion": 2, "providers": []}"#, .newerServer),
        (200, #"{"apiVersion": 1, "providers": []}"#, .noProviders),
    ]) func whyThereIsNothingToSignInWith(status: Int, body: String, expected: SignInError) async {
        await #expect(throws: expected) { try await SignIn.providers(of: address, transport: Door(status, body).transport) }
    }

    @Test func theChallengeIsOfTheVerifierThatIsSentAtTheEnd() async throws {
        let door = Door(), attempt = SignIn(to: address, with: provider, transport: door.transport)
        #expect(attempt.url.path == "/api/v1/auth/oidc/main/start")
        let session = try await attempt.finish(callback(attempt), device: "  Mira's iPhone ")
        #expect(session.key == "k" && session.user == ServerUser(id: "u1", username: "mira"))
        let sent = try door.sent
        #expect(sent["code"] == "c1" && sent["device"] == "Mira's iPhone")
        let verifier = try #require(sent["verifier"])
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        #expect(query(attempt.url, "challenge") == challenge)
        #expect(verifier.count == 43 && challenge.count == 43 && query(attempt.url, "state").count >= 16)
        #expect(!attempt.url.absoluteString.contains(verifier))
    }

    @Test func eachAttemptHasItsOwn() {
        let attempts = (0..<2).map { _ in SignIn(to: address, with: provider) }
        for name in ["challenge", "state"] { #expect(query(attempts[0].url, name) != query(attempts[1].url, name)) }
    }

    @Test(arguments: [("", "iPhone"), ("   ", "iPhone"), (String(repeating: "a", count: 150), String(repeating: "a", count: 100))])
    func theDeviceHasAName(device: String, sent: String) async throws {
        let door = Door(), attempt = SignIn(to: address, with: provider, transport: door.transport)
        _ = try await attempt.finish(callback(attempt), device: device)
        #expect(try door.sent["device"] == sent)
    }

    /// Nothing is sent for an answer that isn't to this attempt, or that says it didn't work.
    @Test(arguments: [("code=c1", "other", "dk.frankbille.kortopia", SignInError.failed), ("code=c1", "", "https", .failed),
                      ("error=cancelled", "", "dk.frankbille.kortopia", .cancelled), ("error=failed", "", "dk.frankbille.kortopia", .failed),
                      ("error=cancelled", "other", "dk.frankbille.kortopia", .failed), ("nothing=1", "", "dk.frankbille.kortopia", .failed)])
    func anAnswerThatGivesNoSession(rest: String, state: String, scheme: String, expected: SignInError) async {
        let door = Door(), attempt = SignIn(to: address, with: provider, transport: door.transport)
        await #expect(throws: expected) { try await attempt.finish(callback(attempt, rest, state: state.isEmpty ? nil : state, scheme: scheme), device: "") }
        #expect(door.requests.withLock { $0.isEmpty })
    }

    @Test(arguments: [(403, #"{"code": "no_user"}"#, SignInError.noUser), (403, #"{"code": "not_in_group"}"#, .notInGroup),
                      (429, #"{"code": "too_many_attempts"}"#, .tooManyAttempts), (429, "<html>", .tooManyAttempts), (0, "", .noAnswer),
                      (400, #"{"code": "invalid_code"}"#, .failed), (200, "<html>", .failed)])
    func aCodeThatGivesNoSession(status: Int, body: String, expected: SignInError) async {
        let attempt = SignIn(to: address, with: provider, transport: Door(status, body).transport)
        await #expect(throws: expected) { try await attempt.finish(callback(attempt), device: "") }
    }
}
