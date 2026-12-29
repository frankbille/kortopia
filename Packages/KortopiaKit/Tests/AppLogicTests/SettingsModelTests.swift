import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

@Suite struct SettingsModelTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "SettingsModelTests-\(UUID().uuidString)")
    private var pictures: URL { root.appending(path: "server/pictures") }
    private var scans: URL { root.appending(path: "scans") }
    private var cardData: URL { root.appending(path: "CardData") }

    private func write(_ text: String, _ path: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func set(_ path: String, _ name: String, _ date: String, cards: Int) throws {
        let entries = Array(repeating: #"{"id":"a","name":"Pineco"}"#, count: cards).joined(separator: ",")
        try write(#"{"name":"\#(name)","releaseDate":"\#(date)","official":1,"cards":[\#(entries)]}"#, "CardData/\(path)")
    }

    private func model(deleted: @escaping () -> Void = {}) -> SettingsModel {
        SettingsModel(pictures: CardImageStore(folder: pictures) { _, _, _ in throw ServerError.noAnswer }, scans: scans, cardData: cardData,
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
        let model = model()
        #expect(model.pictures == nil && model.scans == nil && model.known == nil && !model.deleting)
    }

    @Test func showsWhatIsOnThePhone() async throws {
        try phone()
        try set("en/old.json", "Old", "2020-01-01", cards: 5)
        try set("en/small.json", "Promos", "2025-05-01", cards: 1)
        try set("en/new.json", "Newest", "2025-05-01", cards: 3)
        try set("ja/other.json", "ポ", "2024-01-01", cards: 2)
        try write("not a set", "CardData/en/broken.json")
        try write("fingerprints", "CardData/en/new.prints")
        try write("about", "CardData/README.md")
        let model = model()
        await model.load()
        #expect(model.pictures == FolderSize(files: 2, bytes: 8))
        // The frames are counted, and all of it takes room.
        #expect(model.scans == FolderSize(files: 2, bytes: 9))
        #expect(model.known == SettingsModel.KnownCards(cards: 11, newestSet: "Newest"))
    }

    @Test func withoutFilesThereIsNothing() async throws {
        let model = model()
        await model.load()
        #expect(model.pictures == FolderSize() && model.scans == FolderSize() && model.known == nil)
        // Looking makes no folders.
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func aClosedScreenKeepsWhatItHad() async throws {
        try phone()
        let model = model()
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
        let model = model { told += 1 }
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
        let model = model { told += 1 }
        async let first: Void = model.deletePictures()
        async let second: Void = model.deletePictures()
        _ = await (first, second)
        #expect(told == 1 && !model.deleting && model.pictures == FolderSize())
    }

    @Test func aCountFromBeforeTheDeletionSaysNothing() async throws {
        try phone()
        for number in 0..<500 { try write("1", "server/pictures/en/\(number)/small-v1") }
        let model = model()
        async let load: Void = model.load()
        async let deletion: Void = model.deletePictures()
        _ = await (load, deletion)
        #expect(model.pictures == FolderSize())
    }
}
