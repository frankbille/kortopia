import Foundation
import os
@testable import KortopiaKit

func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "KortopiaKitTests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!)
}

func card(_ ref: String = "sv01-001", language: String = "en") -> SavedCard {
    SavedCard(id: "\(language)/\(ref)", name: "Pineco", number: "001/198", setID: "sv01", setName: "Scarlet & Violet",
              image: "https://assets.tcgdex.net/\(language)/sv/sv01/001", versions: ["normal", "reverse"])
}

/// A transport that counts requests and answers as told.
final class FakeServer: Sendable {
    struct State {
        var requests: [URLRequest] = []
        var active = 0
        var mostActive = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let answer: @Sendable (URL) throws -> (Int, Data)
    private let delay: Duration

    init(delay: Duration = .zero, answer: @escaping @Sendable (URL) throws -> (Int, Data)) {
        self.delay = delay
        self.answer = answer
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }
    var mostActive: Int { state.withLock { $0.mostActive } }

    var transport: Transport {
        { request in
            self.state.withLock {
                $0.requests.append(request)
                $0.active += 1
                $0.mostActive = max($0.mostActive, $0.active)
            }
            defer { self.state.withLock { $0.active -= 1 } }
            try await Task.sleep(for: self.delay)
            let (status, data) = try self.answer(request.url!)
            return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }
}
