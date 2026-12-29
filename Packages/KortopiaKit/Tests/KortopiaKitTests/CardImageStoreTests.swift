import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os
@testable import KortopiaKit

private func image(_ side: Int, _ type: UTType = .png) -> Data {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

/// A picture of noise, so that half of the file is half of the picture.
private func noise(_ type: UTType) -> Data {
    var value: UInt32 = 1
    let bytes = (0..<64 * 64 * 4).map { _ in
        value = value &* 1_103_515_245 &+ 12345
        return UInt8(value >> 24)
    }
    let pixels = CGDataProvider(data: Data(bytes) as CFData)!
    let drawn = CGImage(width: 64, height: 64, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: pixels, decode: nil,
                        shouldInterpolate: false, intent: .defaultIntent)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, drawn, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

/// The pictures the server has, by version. None: no connection.
private final class Pictures: Sendable {
    let have = OSAllocatedUnfairLock(initialState: ["v1": image(4), "v2": image(8)])
    let asked = OSAllocatedUnfairLock(initialState: [String]())

    var source: CardImageStore.Source {
        { id, size, version in
            self.asked.withLock { $0.append("\(id) \(size.rawValue) \(version)") }
            try await Task.sleep(for: .milliseconds(10))
            guard let data = self.have.withLock({ $0[version] }) else { throw ServerError.noAnswer }
            return data
        }
    }
}

@Suite struct CardImageStoreTests {
    private let pictures = Pictures()
    let folder = temporaryDirectory()
    private var store: CardImageStore { CardImageStore(folder: folder, source: pictures.source) }
    private var files: [String] {
        (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).filter { $0.contains("large-") || $0.contains("small-") }.sorted()
    }

    @Test func isFetchedOnceAlsoWhenAskedTwiceAtTheSameTime() async throws {
        let store = store
        #expect(store.stored("en/a", .small, version: "v1") == nil)
        async let a = store.data(for: "en/a", .small, version: "v1")
        async let b = store.data(for: "en/a", .small, version: "v1")
        #expect(try await [a, b] == [image(4), image(4)])
        #expect(try await store.data(for: "en/a", .small, version: "v1") == image(4))
        #expect(pictures.asked.withLock { $0 } == ["en/a small v1"])
    }

    @Test func isKeptWithLargeAndSmallApart() async throws {
        _ = try await store.data(for: "en/a", .small, version: "v1")
        #expect(store.stored("en/a", .small, version: "v1") == image(4))
        #expect(store.stored("en/a", .large, version: "v1") == nil)
        _ = try await store.data(for: "en/a", .large, version: "v2")
        #expect(store.stored("en/a", .small, version: nil) == image(4))
        #expect(store.stored("en/a", .large, version: nil) == image(8))
        #expect(store.stored("en/b", .small, version: nil) == nil)
    }

    @Test func aNewVersionTakesTheOldOnesPlaceWhenItHasCome() async throws {
        let store = store
        _ = try await store.data(for: "en/a", .small, version: "v1")
        let new = pictures.have.withLock { $0.removeValue(forKey: "v2")! }
        #expect(store.stored("en/a", .small, version: "v2") == image(4))
        await #expect(throws: ServerError.noAnswer) { try await store.data(for: "en/a", .small, version: "v2") }
        #expect(store.stored("en/a", .small, version: "v2") == image(4))
        pictures.have.withLock { $0["v2"] = new }
        #expect(try await store.data(for: "en/a", .small, version: "v2") == new)
        #expect(store.stored("en/a", .small, version: nil) == new)
        #expect(files == ["en/a/small-v2"])
    }

    /// A download of an older version that ends after the newer one removes the newer one.
    @Test func anOldVersionThatComesLateLeavesTheNewOne() async throws {
        let (newHasCome, come) = AsyncStream.makeStream(of: Void.self)
        let store = CardImageStore(folder: folder) { _, _, version in
            if version == "v1" { for await _ in newHasCome {} }
            return image(version == "v1" ? 4 : 8)
        }
        let old = Task { try await store.data(for: "en/a", .small, version: "v1") }
        _ = try await store.data(for: "en/a", .small, version: "v2")
        come.finish()
        _ = try await old.value
        withKnownIssue { #expect(files == ["en/a/small-v2"]) }
    }

    @Test(arguments: [Data(), Data("<html>Not found</html>".utf8), image(64).prefix(30)])
    func whatIsNoWholePictureIsNotKept(body: Data) async {
        pictures.have.withLock { $0["v1"] = body }
        await #expect(throws: ServerError.unreadable) { try await store.data(for: "en/a", .large, version: "v1") }
        #expect(store.stored("en/a", .large, version: "v1") == nil)
        #expect(files.isEmpty)
    }

    /// ImageIO calls the data complete and makes a picture of the part that is there. Cut-off WebP files are rejected.
    @Test(arguments: [UTType.png, .jpeg]) func aPictureThatIsCutOffHalfWayIsNotKept(type: UTType) async {
        let whole = noise(type)
        pictures.have.withLock { $0["v1"] = whole.prefix(whole.count / 2) }
        _ = try? await store.data(for: "en/a", .large, version: "v1")
        withKnownIssue { #expect(files.isEmpty) }
    }

    @Test func comesFromTheServerAsTheUser() async throws {
        let asked = OSAllocatedUnfairLock(initialState: [URLRequest]())
        let account = Account(id: "a", server: ServerAddress("cards.example.org")!, user: ServerUser(id: "mira", username: "mira"))
        let keys = KeysInMemory()
        try keys.save(SavedKey(key: "k1", since: Date()), for: "a")
        let connection = ServerConnection(account: account, keys: keys) { request in
            asked.withLock { $0.append(request) }
            return (picture, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let store = CardImageStore(folder: folder, server: connection)
        #expect(try await store.data(for: "en/odd-%3F", .small, version: "a+1 b") == picture)
        let request = try #require(asked.withLock { $0.first })
        #expect(request.url?.absoluteString == "https://cards.example.org/api/v1/images/en/odd-%253F/small?v=a%2B1%20b")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer k1")
        await #expect(throws: ServerError.unreadable) { try await store.data(for: "no-language", .small, version: "v1") }
        #expect(asked.withLock { $0.count } == 1)
    }

    @Test(arguments: ["en/odd-%3F", "en/a/b", "en/a b?#", "ja/ポ-001"])
    func oddIdsStayInTheirOwnFolder(id: String) async throws {
        let store = CardImageStore(folder: folder) { _, _, _ in picture }
        _ = try await store.data(for: id, .small, version: "v/../1")
        #expect(store.stored(id, .small, version: "v/../1") == picture)
        #expect(files.count == 1 && files[0].split(separator: "/").count == 3)
    }
}
