import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import KortopiaKit

@Suite struct CardImageStoreTests {
    let directory = temporaryDirectory().appending(path: "images")
    let image = "https://assets.tcgdex.net/en/sv/sv08.5/001"

    static let picture: Data = {
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }()

    @Test func downloadsOnceAndKeeps() async throws {
        let server = FakeServer(delay: .milliseconds(20)) { _ in (200, Self.picture) }
        let store = CardImageStore(directory: directory, transport: server.transport)
        #expect(store.stored(image, size: .low) == nil)
        async let a = store.data(for: image, size: .low)
        async let b = store.data(for: image, size: .low)
        #expect(try await a == Self.picture)
        #expect(try await b == Self.picture)
        #expect(server.requests.map(\.url?.absoluteString) == [image + "/low.webp"])
        #expect(store.stored(image, size: .high) == nil)

        let reopened = CardImageStore(directory: directory, transport: server.transport)
        #expect(reopened.stored(image, size: .low) == Self.picture)
        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test(arguments: [(404, Data("Not found".utf8)), (200, Data("<html>".utf8)), (200, picture.prefix(30))])
    func keepsNothingThatIsNoImage(status: Int, body: Data) async {
        let server = FakeServer { _ in (status, body) }
        let store = CardImageStore(directory: directory, transport: server.transport)
        await #expect(throws: (any Error).self) { try await store.data(for: image, size: .high) }
        #expect(store.stored(image, size: .high) == nil)
    }

    @Test func bundledImagesAreSmallAndEnglish() async throws {
        let bundled = temporaryDirectory()
        try Data("bundled".utf8).write(to: bundled.appending(path: "sv08.5-001.webp"))
        let server = FakeServer { _ in (200, Self.picture) }
        let store = CardImageStore(directory: directory, bundled: bundled, transport: server.transport)
        #expect(try await store.data(for: image, size: .low) == Data("bundled".utf8))
        #expect(server.requests.isEmpty)
        #expect(try await store.data(for: image, size: .high) == Self.picture)
        let japanese = image.replacingOccurrences(of: "/en/", with: "/ja/")
        #expect(store.stored(japanese, size: .low) == nil)
        #expect(try await store.data(for: japanese, size: .low) == Self.picture)
    }
}
