import Foundation
import GRDB
import Testing
import os
@testable import KortopiaKit

/// An invented fingerprint: all of one byte.
private func fingerprint(_ byte: UInt8) -> Data { Data(repeating: byte, count: FingerprintStore.bytes) }

/// The bytes of a row as the scanner sees them.
private extension ScannerCards {
    func row(_ row: Int32) -> Data {
        let start = prints.startIndex + Int(row) * FingerprintStore.bytes
        return prints.subdata(in: start..<start + FingerprintStore.bytes)
    }

    /// Card id -> the first byte of each of its fingerprints.
    var bytes: [String: [UInt8]] {
        var found: [String: [UInt8]] = [:]
        for (at, row) in rows.enumerated() { found[cards[Int(rowOwner[at])].id, default: []].append(self.row(row).first!) }
        return found
    }
}

/// The scanner's fingerprints on the phone.
@Suite struct FingerprintTests {
    let server = PretendServer()
    let phone: Phone
    let folder = temporaryDirectory()
    /// How many more writes to the file succeed. Then the next one writes half and fails, as when the phone is full.
    private let room = OSAllocatedUnfairLock(initialState: Int.max)
    let store: FingerprintStore
    let engine: SyncEngine
    let came = OSAllocatedUnfairLock(initialState: [SyncedData]())

    init() throws {
        phone = try Phone(server)
        store = try FingerprintStore(folder: folder, method: "test1", writer: Self.writer(room))
        engine = SyncEngine(server: phone.connection, portfolio: nil, catalog: phone.catalog, fingerprints: store) { [came] data in
            came.withLock { $0.append(data) }
        } changed: { [phone] data in phone.changed.withLock { $0.append(data) } }
    }

    private static func writer(_ room: OSAllocatedUnfairLock<Int>) -> RowFile.Write {
        { file, bytes, offset in
            let fails = room.withLock { left in
                defer { left -= 1 }
                return left <= 0
            }
            guard fails else { return try RowFile.pwriteAll(file, bytes, offset) }
            try RowFile.pwriteAll(file, bytes.prefix(bytes.count / 2), offset)
            throw POSIXError(.ENOSPC)
        }
    }

    private var catalog: Catalog { phone.catalog }
    private var changed: [SyncedData] { phone.changed.withLock { $0 } }
    private func sync() async throws { try await engine.sync(.everything) }
    private func scanner(_ language: String = "en", of store: FingerprintStore? = nil) throws -> ScannerCards? {
        try (store ?? self.store).scannerCards(from: catalog, languages: [language]).first
    }
    private var file: URL { folder.appending(path: "fingerprints-test1/en.prints") }
    private var fileRows: Int { (try! Data(contentsOf: file)).count / FingerprintStore.bytes }
    private var files: [String] {
        (try! FileManager.default.contentsOfDirectory(atPath: store.folder.path)).filter { !$0.hasPrefix("fingerprints.sqlite") }.sorted()
    }

    private func deliver(_ prints: [String: [Data]]) {
        server.deliver(cards: Dictionary(uniqueKeysWithValues: prints.keys.map { ($0, "Pineco") }))
        server.deliver(fingerprints: prints)
    }

    @Test func eachLanguageHasAFeedAndACursorOfItsOwnEnglishFirst() async throws {
        deliver(["en/sv01-001": [fingerprint(1)], "ja/sv01-001": [fingerprint(2)]])
        try await sync()
        let first = ["prices en", "cards en", "fingerprints en", "prices ja,zh-tw,zh-cn", "cards ja,zh-tw,zh-cn",
                     "fingerprints ja", "fingerprints zh-tw", "fingerprints zh-cn"]
        #expect(server.asked == first)
        #expect(changed == [.prices, .cards, .fingerprints, .prices, .cards, .fingerprints, .fingerprints, .fingerprints])
        #expect(came.withLock { $0 } == [.cards, .fingerprints, .cards, .fingerprints, .fingerprints, .fingerprints])
        // Every cursor is taken by the feed it came from: the server would refuse another's.
        try await sync()
        #expect(server.asked == first + first && changed.count == 8)
        #expect(catalog.isComplete(.cards) && catalog.isComplete(.prices))
    }

    @Test func thePageSaysWhichMethodIsAskedFor() {
        #expect(FingerprintFeed(store: store, language: "ja").query == [URLQueryItem(name: "method", value: "test1"), URLQueryItem(name: "language", value: "ja")])
    }

    @Test func theSameIdInTwoLanguagesIsKeptApart() async throws {
        let ids = ["en/sv01-001", "ja/sv01-001", "zh-tw/sv01-001"]
        deliver([ids[0]: [fingerprint(1)], ids[1]: [fingerprint(2)], ids[2]: [fingerprint(3), fingerprint(4)]])
        server.deliver(prices: [ids[0]: 100, ids[1]: 200])
        try await sync()
        let all = try store.scannerCards(from: catalog)
        #expect(all.map(\.language) == ["en", "ja", "zh-tw"]) // none of zh-cn
        #expect(all.map(\.bytes) == [[ids[0]: [1]], [ids[1]: [2]], [ids[2]: [3, 4]]])
        #expect(all.map { $0.cards.map(\.setID) } == [["sv01"], ["sv01"], ["sv01"]])
        #expect(catalog.prices(ids).mapValues { $0.value(for: "normal") } == [ids[0]: 1, ids[1]: 2])
        #expect(catalog.set("ja/sv01")?.cards.map(\.id) == [ids[1]])
    }

    @Test func whatCameReplacesAllTheCardHad() async throws {
        deliver(["en/a": [fingerprint(1)], "en/b": [fingerprint(2), fingerprint(3)], "en/c": [fingerprint(4)]])
        try await sync()
        server.deliver(fingerprints: ["en/a": [fingerprint(5), fingerprint(6)], "en/b": []])
        try await sync()
        #expect(try scanner()?.bytes == ["en/a": [5, 6], "en/c": [4]])
        #expect(try scanner()?.cards.map(\.id) == ["en/a", "en/b", "en/c"])
    }

    @Test func aMappedFileKeepsItsRowsWhateverComesAfter() async throws {
        let ids = (0..<1500).map { String(format: "en/a-%04d", $0) }
        deliver(Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, [fingerprint(UInt8($0 % 200))]) }))
        try await sync()
        let before = try #require(try scanner())
        let bytes = before.rows.map { before.row($0) }
        // Fewer than a thousand nobody's: the file is only added to.
        server.deliver(fingerprints: Dictionary(uniqueKeysWithValues: ids.prefix(900).map { ($0, [fingerprint(201)]) }))
        try await sync()
        #expect(fileRows == 2400 && files == ["en.prints"])
        #expect(before.rows.map { before.row($0) } == bytes)
        // Now it is worth making a new one.
        server.deliver(fingerprints: Dictionary(uniqueKeysWithValues: ids.suffix(600).map { ($0, [fingerprint(202)]) }))
        try await sync()
        #expect(files == ["en-2.prints"])
        #expect(try Data(contentsOf: folder.appending(path: "fingerprints-test1/en-2.prints")).count == 1500 * FingerprintStore.bytes)
        #expect(before.rows.map { before.row($0) } == bytes)
        let after = try #require(try scanner())
        #expect(after.rows.count == 1500 && after.rows.sorted() == Array(0..<1500))
        #expect(after.bytes == Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, [$0 < 900 ? 201 : 202]) }))
        // And back again, to the first name.
        server.deliver(fingerprints: Dictionary(uniqueKeysWithValues: ids.map { ($0, [fingerprint(203)]) }))
        try await sync()
        #expect(files == ["en.prints"] && fileRows == 1500)
        #expect(after.row(after.rows[0]) == fingerprint(201))
    }

    @Test func withoutRoomToTidyTheOldFileStays() async throws {
        let ids = (0..<1200).map { String(format: "en/a-%04d", $0) }
        deliver(Dictionary(uniqueKeysWithValues: ids.map { ($0, [fingerprint(1)]) }))
        try await sync()
        server.deliver(fingerprints: Dictionary(uniqueKeysWithValues: ids.map { ($0, [fingerprint(2)]) }))
        // The first 500 cards come per page; all their writes work, the one of the new file doesn't.
        room.withLock { $0 = 1200 }
        try await sync()
        #expect(files == ["en.prints"] && fileRows == 2400)
        #expect(try scanner()?.bytes == Dictionary(uniqueKeysWithValues: ids.map { ($0, [2]) }))
    }

    @Test func aWriteThatFailsLeavesWhatWasThereAndTheNextSyncGoesOn() async throws {
        deliver(["en/a": [fingerprint(1)], "en/b": [fingerprint(2)]])
        try await sync()
        server.deliver(cards: ["en/c": "Pineco"])
        server.deliver(fingerprints: ["en/a": [fingerprint(3)], "en/c": [fingerprint(4)]])
        let cursor = try await store.cursor(of: "en")
        room.withLock { $0 = 1 } // the first of the page works, the second is cut off half way
        await #expect(throws: POSIXError(.ENOSPC)) { try await sync() }
        #expect(try scanner()?.bytes == ["en/a": [1], "en/b": [2]])
        #expect(try await store.cursor(of: "en") == cursor)
        #expect(fileRows == 3) // what was left after the two saved rows, and half a row
        // Opened again, the file is still longer than what counts.
        #expect(try scanner(of: FingerprintStore(folder: folder, method: "test1"))?.bytes == ["en/a": [1], "en/b": [2]])
        room.withLock { $0 = .max }
        try await sync()
        #expect(try scanner()?.bytes == ["en/a": [3], "en/b": [2], "en/c": [4]])
        #expect(fileRows == 4) // written over
    }

    @Test func whatIsAfterTheLastSavedRowIsWrittenOver() async throws {
        deliver(["en/a": [fingerprint(1)]])
        try await sync()
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(repeating: 9, count: 5000))
        try handle.close()
        deliver(["en/b": [fingerprint(2)]])
        try await sync()
        #expect(try scanner()?.bytes == ["en/a": [1], "en/b": [2]])
        #expect(try Data(contentsOf: file).subdata(in: 0..<6144) == fingerprint(1) + fingerprint(2))
    }

    @Test func aFingerprintOfAnotherSizeIsRefused() async throws {
        deliver(["en/a": [fingerprint(1)]])
        try await sync()
        server.deliver(fingerprints: ["en/a": [Data(count: 100)], "en/b": [fingerprint(2)]])
        await #expect(throws: ServerError.unreadable) { try await sync() }
        #expect(try scanner()?.bytes == ["en/a": [1]] && fileRows == 1)
    }

    @Test func aServerWithoutTheMethodKeepsEverythingAndIsNoError() async throws {
        deliver(["en/a": [fingerprint(1)]])
        try await sync()
        #expect(!store.serverHasNone)
        server.change { $0.noFingerprints = true }
        let asked = server.asked.count
        try await sync()
        #expect(store.serverHasNone)
        #expect(server.asked.dropFirst(asked).filter { $0.hasPrefix("fingerprints") }.count == 4)
        #expect(try scanner()?.bytes == ["en/a": [1]])
        server.change { $0.noFingerprints = false }
        try await sync() // asked again
        #expect(!store.serverHasNone)
    }

    @Test func startingOverReplacesWhatComesAndKeepsTheRest() async throws {
        deliver(["en/a": [fingerprint(1)], "en/b": [fingerprint(2)], "ja/a": [fingerprint(3)]])
        try await sync()
        server.change { $0.epoch += 1; $0.fingerprints.removeAll { $0.id == "en/b" } }
        server.deliver(fingerprints: ["en/a": [fingerprint(4)]])
        try await sync()
        #expect(try scanner()?.bytes == ["en/a": [4], "en/b": [2]])
        #expect(try scanner("ja")?.bytes == ["ja/a": [3]])
        #expect(fileRows == 3) // the same again takes no new room
    }

    @Test func aLanguageIsGivenOnlyWhenAllOfItHasCome() async throws {
        deliver(["en/a": [fingerprint(1)], "en/b": [fingerprint(2)], "en/c": [fingerprint(3)], "ja/a": [fingerprint(4)]])
        // The cards have all come, the fingerprints only one page.
        server.change { $0.pageSize = 2; $0.trouble = Array(repeating: .slow(.zero), count: 4) + [.noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await sync() }
        #expect(catalog.isComplete(.cards, language: "en") && !catalog.isComplete(.cards))
        #expect(!store.isComplete("en", catalog: catalog))
        #expect(try scanner() == nil)
        #expect(store.progress(of: "en", catalog: catalog) == FingerprintProgress(come: 2, expected: 3))
        try await sync()
        #expect(store.isComplete("en", catalog: catalog))
        #expect(store.progress(of: "en", catalog: catalog) == FingerprintProgress(come: 3, expected: 3))
        #expect(store.progress(of: "zh-cn", catalog: catalog) == FingerprintProgress(come: 0, expected: 0))
        #expect(try store.scannerCards(from: catalog).map(\.language) == ["en", "ja"])
        // It stays given while everything comes again.
        server.change { $0.epoch += 1; $0.trouble = [.slow(.zero), .slow(.zero), .slow(.zero), .slow(.zero), .slow(.zero), .slow(.zero), .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await sync() }
        #expect(try scanner()?.bytes == ["en/a": [1], "en/b": [2], "en/c": [3]])
    }

    @Test func theCardsAreInTheOrderOfTheSetsWithAllTheScannerNeeds() async throws {
        func card(_ id: String, _ set: String, _ extra: String = #", "reprinted": false, "stamped": false"#) -> String {
            #"{"id": "en/\#(id)", "set": "en/\#(set)", "name": "Pineco", "number": "1", "versions": ["normal", "reverse"], "images": {"large": "L"}\#(extra)}"#
        }
        let sets = #"{"id": "en/a", "name": "Later", "releaseDate": "2030-02-01", "official": 12}, {"id": "en/b", "name": "Earlier", "releaseDate": "2030-01-01"}"#
        let cards = [card("a-1", "a"), card("b-2", "b"), card("b-1", "b", #", "printed": "SV 1", "illustrator": "Somebody", "reprinted": true, "stamped": true"#)]
        let page = #"{"cursor": "c", "more": false, "sets": [\#(sets)], "cards": [\#(cards.joined(separator: ","))], "removedSets": [], "removedCards": []}"#
        server.change { $0.trouble = [.slow(.zero), .answer(200, page)] }
        server.deliver(fingerprints: ["en/a-1": [fingerprint(1)], "en/b-1": [fingerprint(2)], "en/gone": [fingerprint(3)]])
        try await sync()
        let found = try #require(try scanner())
        #expect(found.cards.map(\.id) == ["en/b-1", "en/b-2", "en/a-1"])
        #expect(found.cards[0] == ScannerCards.Entry(id: "en/b-1", setID: "b", setName: "Earlier", official: 0, releaseDate: "2030-01-01", name: "Pineco",
                                                     number: "1", printed: "SV 1", versions: ["normal", "reverse"], illustrator: "Somebody",
                                                     reprinted: true, stamped: true))
        #expect(found.cards[2].official == 12 && found.cards[2].printed == nil && !found.cards[2].reprinted)
        // Only those of cards that the app has, in the order of the cards.
        #expect(found.rowOwner == [0, 2])
        #expect(found.rows.map { found.row($0).first } == [2, 1])
    }

    @Test func anotherMethodsFolderAndUnknownFilesAreRemoved() async throws {
        deliver(["en/a": [fingerprint(1)]])
        try await sync()
        for name in ["en-2.prints", "left"] { try Data("x".utf8).write(to: store.folder.appending(path: name)) }
        try Data("x".utf8).write(to: folder.appending(path: "other"))
        _ = try FingerprintStore(folder: folder, method: "test1")
        #expect(files == ["en.prints"])
        let other = try FingerprintStore(folder: folder, method: "test2")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["fingerprints-test2", "other"])
        #expect(try await other.cursor(of: "en") == nil)
    }

    @Test(arguments: ["damaged", "a file that is too short"])
    func whatCannotBeUsedIsBegunAnew(wrong: String) async throws {
        deliver(["en/a": [fingerprint(1)]])
        try await sync()
        store.close()
        if wrong == "damaged" {
            for end in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: store.folder.path + "/fingerprints.sqlite" + end) }
            try Data(String(repeating: "broken ", count: 1000).utf8).write(to: store.folder.appending(path: "fingerprints.sqlite"))
        } else {
            try Data(count: 10).write(to: file)
        }
        let again = try FingerprintStore(folder: folder, method: "test1")
        #expect(try await again.cursor(of: "en") == nil)
        #expect(!again.isComplete("en", catalog: catalog))
    }

    @Test func signingOutAndInKeepsThem() async throws {
        let server = phone.store.catalogFolder(of: self.server.address)
        let kept = try FingerprintStore(folder: server, method: "test1")
        _ = try await kept.save(FingerprintFeed.Page(cursor: "c", more: false, cards: [.init(card: "en/a", fingerprints: [fingerprint(1)])]), of: "en")
        try phone.store.signOut(phone.connection)
        _ = try phone.store.signIn(ServerSession(key: "k", user: ServerUser(id: "u", username: "u")), to: self.server.address)
        phone.store.tidy()
        let again = try FingerprintStore(folder: phone.store.catalogFolder(of: self.server.address), method: "test1")
        #expect(try await again.cursor(of: "en") == "c")
        #expect(try await again.size().bytes > 3000)
    }
}

/// A catalog as the app before the other languages saved it.
@Suite struct CatalogMigrationTests {
    let server = PretendServer()

    @Test func whatWasThereIsShownUntilItHasComeAgain() async throws {
        let phone = try Phone(server)
        let folder = temporaryDirectory()
        do {
            let old = try DatabasePool(path: folder.appending(path: "catalog-1.sqlite").path)
            try Catalog.migrator.migrate(old, upTo: "rates")
            try await old.write { db in
                try db.execute(sql: "INSERT INTO cardSet VALUES ('en/sv01', 'Scarlet & Violet', NULL, 198, 1)")
                for (id, name) in [("en/sv01-001", "Old name"), ("en/sv01-002", "Gone")] {
                    try db.execute(sql: "INSERT INTO card VALUES (?, 'en/sv01', ?, '001', '[\"normal\"]', NULL, NULL, 1)", arguments: [id, name])
                    try db.execute(sql: "INSERT INTO price VALUES (?, 'normal', 'cardmarket', 'EUR', 100, NULL, 1)", arguments: [id])
                }
                try db.execute(sql: "INSERT INTO feed VALUES ('cards', '1.9.x', 1, 0, 1), ('prices', 'en|1.9.x', 1, 0, 1)")
            }
            try old.close()
        }
        let catalog = try Catalog(folder: folder)
        #expect(catalog.card("en/sv01-001")?.name == "Old name" && catalog.prices(["en/sv01-002"]).count == 1)
        #expect(!catalog.isComplete(.cards, language: "en") && catalog.isComplete(.prices, language: "en"))
        // A Japanese card that is there already, as if it had come before the English ones.
        try await catalog.db.write { try $0.execute(sql: "INSERT INTO card (id, setID, name, number, versions, round) VALUES ('ja/a', 'ja/s', 'N', '1', '[]', 1)") }
        server.deliver(cards: ["en/sv01-001": "New name"], prices: ["en/sv01-001": 100, "en/sv01-002": 100])
        let engine = SyncEngine(server: phone.connection, portfolio: nil, catalog: catalog) { _ in }
        server.change { $0.trouble = [.slow(.zero), .slow(.zero), .noAnswer] } // prices and English cards, not the others
        await #expect(throws: ServerError.noAnswer) { try await engine.sync(.everything) }
        #expect(catalog.card("en/sv01-001")?.name == "New name" && catalog.card("en/sv01-002") == nil)
        #expect(catalog.card("ja/a") != nil)
        #expect(catalog.isComplete(.cards, language: "en") && !catalog.isComplete(.cards))
    }
}
