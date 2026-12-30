import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import AppLogic
@testable import KortopiaKit

private nonisolated func png(_ side: Int) -> Data {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

/// The server's answer to /me and the provider's picture, by a host name for each test.
private nonisolated final class Both: Sendable {
    static let providers = Mutex<[String: Both]>([:])

    let host = "\(UUID().uuidString.lowercased()).example.org"
    /// The picture's side. Nil: there is none.
    let side = Mutex<Int?>(20)
    /// How often each was asked.
    let asked = Mutex((me: 0, picture: 0))
    /// The answer to /me waits until this is false.
    let held = Mutex(false)
    let folder = FileManager.default.temporaryDirectory.appending(path: "AppLogicTests-\(UUID().uuidString)")

    init() { Self.providers.withLock { $0[host] = self } }

    var transport: Transport {
        { request in
            self.asked.withLock { $0.me += 1 }
            while self.held.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
            let picture = self.side.withLock { $0 }.map { #", "picture": "https://\#(self.host)/\#($0).png""# } ?? ""
            return (Data(#"{"id": "mira"\#(picture)}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    func store() -> UserPictureStore {
        let account = Account(id: "a", server: ServerAddress("cards.example.org")!, user: ServerUser(id: "mira", username: "mira"))
        let keys = KeysInMemory()
        try! keys.save(SavedKey(key: "k1", since: Date()), for: account.id)
        let configuration = UserPictureStore.configuration
        configuration.protocolClasses = [PictureProtocol.self]
        // A busy Mac can take longer than the real one.
        configuration.timeoutIntervalForRequest = 3600
        return UserPictureStore(folder: folder, server: ServerConnection(account: account, keys: keys, transport: transport), configuration: configuration)
    }
}

private nonisolated final class PictureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        guard let both = Both.providers.withLock({ $0[url.host()!] }), let side = Int(url.deletingPathExtension().lastPathComponent) else { return }
        both.asked.withLock { $0.picture += 1 }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: png(side))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func until(_ done: () -> Bool) async throws {
    for _ in 0..<1000 where !done() { try await Task.sleep(for: .milliseconds(2)) }
    #expect(done())
}

@Suite struct UserPictureModelTests {
    private let both = Both()

    @Test func showsTheCopyFromTheFirstMomentAndWhatComesAfter() async throws {
        #expect(UserPicture(store: both.store()).image == nil)
        let first = UserPicture(store: both.store())
        first.look(.opened)
        try await until { first.image?.width == 20 }
        // After a restart, without asking anybody.
        let picture = UserPicture(store: both.store())
        #expect(picture.image?.width == 20 && both.asked.withLock { $0 } == (1, 1))
        both.side.withLock { $0 = 30 }
        picture.look(.opened)
        try await until { picture.image?.width == 30 }
        both.side.withLock { $0 = nil }
        picture.look(.opened)
        try await until { picture.image == nil }
        #expect(UserPicture(store: both.store()).image == nil)
        await picture.close()
        try? FileManager.default.removeItem(at: both.folder)
    }

    @Test(arguments: [(UserPictureStore.Reason.settings, 2), (.opened, 1)])
    func theSettingsAskedWhileItRunsAsksOnceMore(reason: UserPictureStore.Reason, times: Int) async throws {
        both.held.withLock { $0 = true }
        let picture = UserPicture(store: both.store())
        picture.look(.opened)
        try await until { both.asked.withLock { $0.me } == 1 }
        picture.look(reason)
        picture.look(reason)
        both.held.withLock { $0 = false }
        try await until { picture.image != nil && both.asked.withLock { $0.me } == times }
        try await Task.sleep(for: .milliseconds(30))
        #expect(both.asked.withLock { $0 } == (times, 1))
        await picture.close()
        try? FileManager.default.removeItem(at: both.folder)
    }

    @Test func nothingIsAskedOnceItIsClosed() async throws {
        let picture = UserPicture(store: both.store())
        await picture.close()
        picture.look(.settings)
        try await Task.sleep(for: .milliseconds(20))
        #expect(picture.image == nil && both.asked.withLock { $0 } == (0, 0))
    }
}
