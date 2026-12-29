import Foundation
import Testing
@testable import KortopiaKit

private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

/// Everything below a folder, without what is below `leaving`: path -> contents, nothing for a folder.
private func snapshot(_ root: URL, without leaving: String) throws -> [String: Data] {
    var found: [String: Data] = [:]
    for path in FileManager.default.enumerator(atPath: root.path)!.allObjects as! [String] where path != leaving && !path.hasPrefix(leaving + "/") {
        var folder: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: root.appending(path: path).path, isDirectory: &folder)
        found[path] = folder.boolValue ? Data() : try Data(contentsOf: root.appending(path: path))
    }
    return found
}

/// A phone's files, with all that is beside the pictures.
private struct Files {
    let root = temporaryDirectory()
    let portfolio: PortfolioDatabase
    let catalog: Catalog
    var server: URL { root.appending(path: "Kortopia/servers/x") }
    var pictures: URL { server.appending(path: "pictures") }

    init() throws {
        let kortopia = root.appending(path: "Kortopia"), server = kortopia.appending(path: "servers/x")
        portfolio = try PortfolioDatabase(url: kortopia.appending(path: "users/a/portfolio.sqlite"), owner: "mira")
        try portfolio.add(card(), version: "normal")
        catalog = try Catalog(folder: server)
        try catalog.store(CatalogSet(id: "en/sv01", name: "Scarlet & Violet", releaseDate: "2023-03-31", official: 198, cards: [card()]))
        try catalog.store(CardPrices(cardID: "en/sv01-001", prices: [VersionPrice(version: "normal", eur: 1.5)]))
        for (path, text) in [("account.json", "{}"), ("servers/y/pictures/en/a/small-v1", "other server"), ("servers/x/pictures-old/keep", "keep"),
                             ("servers/x/pictures-deleted", "no dash after it")] {
            try write(text, to: kortopia.appending(path: path))
        }
        try write("frame", to: root.appending(path: "scans/frames/1.jpg"))
        try write("{}\n", to: root.appending(path: "scans/log.jsonl"))
    }

    /// The two databases are still there, and can be read and written.
    func expectIntact() throws {
        #expect(try portfolio.unsent() == 1)
        #expect(try portfolio.entries().map(\.card) == [card()])
        #expect(catalog.card("en/sv01-001")?.name == "Pineco")
        #expect(catalog.prices(["en/sv01-001"])["en/sv01-001"]?.prices.first?.eur == 1.5)
        try catalog.store(CardPrices(cardID: "en/sv01-001", prices: [VersionPrice(version: "normal", eur: 2)]))
        #expect(catalog.prices(["en/sv01-001"])["en/sv01-001"]?.prices.first?.eur == 2)
        try portfolio.add(card("sv01-002"), version: "normal")
        #expect(try portfolio.unsent() == 2)
    }

    func left() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: server.path).filter { $0.hasPrefix("pictures-deleted-") }
    }
}

@Suite struct PictureDeletionTests {
    @Test func theSizeIsOfTheFilesInTheFolderOnly() async throws {
        let root = temporaryDirectory(), folder = root.appending(path: "pictures")
        #expect(try await FolderSize.of([folder]) == FolderSize())
        let store = CardImageStore(folder: folder) { _, _, _ in picture }
        #expect(try await store.size() == FolderSize())
        try write("12345", to: folder.appending(path: "en/a/small-v1"))
        try write("123", to: folder.appending(path: "en/a/large-v1"))
        try write("1", to: folder.appending(path: "ja/b/small-v1"))
        try write("beside", to: root.appending(path: "catalog-1.sqlite"))
        try write("beside", to: root.appending(path: "pictures-old/keep"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: root.appending(path: "pictures-old"))
        #expect(try await store.size() == FolderSize(files: 3, bytes: 9))
    }

    @Test func countingStopsWhenItIsCancelled() async throws {
        let folder = temporaryDirectory()
        try write("1", to: folder.appending(path: "a"))
        let count = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await FolderSize.of([folder])
        }
        count.cancel()
        await #expect(throws: CancellationError.self) { try await count.value }
    }

    @Test func deletingRemovesThePicturesAndNothingElse() async throws {
        let files = try Files()
        let store = CardImageStore(folder: files.pictures) { _, _, _ in picture }
        for id in ["en/sv01-001", "en/sv01-002"] {
            _ = try await store.data(for: id, .small, version: "v1")
            _ = try await store.data(for: id, .large, version: "v1")
        }
        let before = try snapshot(files.root, without: "Kortopia/servers/x/pictures")
        #expect(before.keys.contains("Kortopia/users/a/portfolio.sqlite") && before.keys.contains("Kortopia/servers/x/catalog-1.sqlite"))
        await store.deleteAll()
        #expect(try snapshot(files.root, without: "Kortopia/servers/x/pictures") == before)
        #expect(!FileManager.default.fileExists(atPath: files.pictures.path))
        #expect(try await store.size() == FolderSize())
        // Also when there are none.
        await store.deleteAll()
        #expect(try snapshot(files.root, without: "Kortopia/servers/x/pictures") == before)
        try files.expectIntact()
    }

    @Test func aDeletedPictureIsAskedForAgain() async throws {
        let (asked, ask) = AsyncStream.makeStream(of: Void.self)
        let store = CardImageStore(folder: temporaryDirectory().appending(path: "pictures")) { _, _, version in
            ask.yield()
            guard version == "v1" else { throw ServerError.noAnswer }
            return picture
        }
        _ = try await store.data(for: "en/a", .small, version: "v1")
        await store.deleteAll()
        #expect(store.stored("en/a", .small, version: "v1") == nil && store.stored("en/a", .small, version: nil) == nil)
        _ = try await store.data(for: "en/a", .small, version: "v1")
        ask.finish()
        #expect(await asked.reduce(into: 0) { count, _ in count += 1 } == 2)
        await store.deleteAll()
        // Without a connection there is none.
        await #expect(throws: ServerError.noAnswer) { try await store.data(for: "en/a", .small, version: "v2") }
        #expect(store.stored("en/a", .small, version: "v2") == nil)
    }

    @Test func aPictureOnItsWayWhenTheyAreDeletedStillComes() async throws {
        let files = try Files()
        let (started, start) = AsyncStream.makeStream(of: Void.self), (gate, open) = AsyncStream.makeStream(of: Void.self)
        let store = CardImageStore(folder: files.pictures) { id, _, _ in
            if id == "en/late" {
                start.yield()
                for await _ in gate {}
            }
            return picture
        }
        _ = try await store.data(for: "en/a", .small, version: "v1")
        let late = Task { try await store.data(for: "en/late", .small, version: "v1") }
        for await _ in started { break }
        let before = try snapshot(files.root, without: "Kortopia/servers/x/pictures")
        await store.deleteAll()
        open.finish()
        #expect(try await late.value == picture)
        #expect(try snapshot(files.root, without: "Kortopia/servers/x/pictures") == before)
        #expect(store.stored("en/a", .small, version: "v1") == nil)
        #expect(try await store.data(for: "en/a", .small, version: "v1") == picture)
        #expect(try await store.data(for: "en/late", .small, version: "v1") == picture)
        #expect(store.stored("en/a", .small, version: "v1") == picture && store.stored("en/late", .small, version: "v1") == picture)
        try files.expectIntact()
    }

    @Test func deletingWhileManyAreDownloadedHarmsNothing() async throws {
        let files = try Files()
        let store = CardImageStore(folder: files.pictures) { _, _, _ in
            try await Task.sleep(for: .microseconds(Int.random(in: 0...3000)))
            return picture
        }
        let ids = (0..<300).map { "en/sv01-\($0)" }
        try await withThrowingTaskGroup { group in
            for (number, id) in ids.enumerated() {
                group.addTask {
                    let data = try await store.data(for: id, number % 2 == 0 ? .small : .large, version: "v\(number % 3)")
                    #expect(data == picture)
                }
                if number % 50 == 25 { group.addTask { await store.deleteAll() } }
                if number % 10 == 0 { try await Task.sleep(for: .microseconds(500)) }
            }
            try await group.waitForAll()
        }
        for id in ids {
            #expect(try await store.data(for: id, .small, version: "v1") == picture)
            #expect(store.stored(id, .small, version: "v1") == picture)
        }
        await store.deleteAll()
        #expect(try files.left().isEmpty)
        #expect(try await store.size() == FolderSize())
        try files.expectIntact()
    }

    @Test func whatADeletionThatWasCutOffLeftIsCountedAndRemovedByTheNext() async throws {
        let files = try Files()
        let store = CardImageStore(folder: files.pictures) { _, _, _ in picture }
        try write("12345", to: files.server.appending(path: "pictures-deleted-abc/en/a/small-v1"))
        #expect(try await store.size() == FolderSize(files: 1, bytes: 5))
        let before = try snapshot(files.root, without: "Kortopia/servers/x/pictures-deleted-abc")
        await store.deleteAll()
        #expect(try snapshot(files.root, without: "Kortopia/servers/x/pictures-deleted-abc") == before)
        #expect(try files.left().isEmpty)
    }
}
