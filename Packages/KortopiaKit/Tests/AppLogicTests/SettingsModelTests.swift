import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

@Suite struct SettingsModelTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "SettingsModelTests-\(UUID().uuidString)")
    private var pictures: URL { root.appending(path: "server/pictures") }
    private var scans: URL { root.appending(path: "scans") }

    private func write(_ text: String, _ path: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func set(_ id: String, _ name: String, _ date: String, cards: Int) -> CatalogSet {
        CatalogSet(id: id, name: name, releaseDate: date, official: 1, cards: (1...cards).map { SavedCard(card("\(id.split(separator: "/")[1])-\($0)")) })
    }

    private func model(_ sets: [CatalogSet] = [], deleted: @escaping () -> Void = {}) throws -> SettingsModel {
        let catalog = Catalog.inMemory()
        for set in sets { try catalog.store(set) }
        return
        SettingsModel(pictures: CardImageStore(folder: pictures) { _, _, _ in throw ServerError.noAnswer }, scans: scans, catalog: catalog,
                      deleted: deleted)
    }

    private func phone() throws {
        try write("12345", "server/pictures/en/a/small-v1")
        try write("123", "server/pictures/en/b/large-v1")
        try write("catalog", "server/catalog-1.sqlite")
        try write("1234", "scans/frames/1.jpg")
        try write("12", "scans/frames/2.jpg")
        try write("123", "scans/log.jsonl")
    }

    private func scanFiles() throws -> [String: Data] {
        var found: [String: Data] = [:]
        for path in FileManager.default.enumerator(atPath: scans.path)!.allObjects as! [String] {
            found[path] = (try? Data(contentsOf: scans.appending(path: path))) ?? Data()
        }
        return found
    }

    @Test func nothingIsKnownBeforeItIsAskedFor() throws {
        try phone()
        let model = try model()
        #expect(model.pictures == nil && model.scans == nil && model.known == nil && !model.deleting)
    }

    @Test func showsWhatIsOnThePhone() async throws {
        try phone()
        let model = try model([set("en/old", "Old", "2020-01-01", cards: 5), set("en/small", "Promos", "2025-05-01", cards: 1),
                               set("en/new", "Newest", "2025-05-01", cards: 3), set("ja/other", "ポ", "2026-01-01", cards: 2)])
        await model.load()
        #expect(model.pictures == FolderSize(files: 2, bytes: 8))
        // The frames are counted, and all of it takes room.
        #expect(model.scans == FolderSize(files: 2, bytes: 9))
        #expect(model.known == SettingsModel.Summary(cards: 11, newestSet: "Newest"))
    }

    @Test func withoutFilesThereIsNothing() async throws {
        let model = try model()
        await model.load()
        #expect(model.pictures == FolderSize() && model.scans == FolderSize() && model.known == nil)
        // Looking makes no folders.
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func aClosedScreenKeepsWhatItHad() async throws {
        try phone()
        let model = try model()
        await model.load()
        try write("more", "server/pictures/en/c/small-v1")
        try write("more", "scans/frames/3.jpg")
        let load = Task { await model.load() }
        load.cancel()
        await load.value
        #expect(model.pictures == FolderSize(files: 2, bytes: 8) && model.scans == FolderSize(files: 2, bytes: 9))
        await model.load()
        #expect(model.pictures?.files == 3 && model.scans?.files == 3)
    }

    @Test func deletingRemovesThePicturesAndLeavesTheScans() async throws {
        try phone()
        var told = 0
        let model = try model { told += 1 }
        await model.load()
        let before = try scanFiles()
        await model.deletePictures()
        #expect(model.pictures == FolderSize() && !model.deleting && told == 1)
        #expect(try scanFiles() == before)
        #expect(model.scans == FolderSize(files: 2, bytes: 9))
        #expect(try Data(contentsOf: root.appending(path: "server/catalog-1.sqlite")) == Data("catalog".utf8))
    }

    @Test func oneDeletionAtATime() async throws {
        try phone()
        var told = 0
        let model = try model { told += 1 }
        async let first: Void = model.deletePictures()
        async let second: Void = model.deletePictures()
        _ = await (first, second)
        #expect(told == 1 && !model.deleting && model.pictures == FolderSize())
    }

    @Test func aCountFromBeforeTheDeletionSaysNothing() async throws {
        try phone()
        for number in 0..<500 { try write("1", "server/pictures/en/\(number)/small-v1") }
        let model = try model()
        async let load: Void = model.load()
        async let deletion: Void = model.deletePictures()
        _ = await (load, deletion)
        #expect(model.pictures == FolderSize())
    }
}
