import CardScanner
import Foundation
import os
import Testing
@testable import AppLogic
@testable import KortopiaKit

/// What the scanner gets to scan with, as cards and fingerprints come.
struct KnownCardsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "KnownCardsTests-\(UUID().uuidString)")
    private let catalog: Catalog, store: FingerprintStore
    private let used = OSAllocatedUnfairLock<[CardIndex]>(initialState: []), whole = OSAllocatedUnfairLock<[Bool]>(initialState: [])

    init() throws {
        catalog = .inMemory()
        store = try FingerprintStore(folder: folder, method: CardRecognizer.method)
    }

    private func known() -> KnownCards {
        KnownCards(catalog: catalog, store: store) { [used, whole] index, isWhole in
            used.withLock { $0.append(index) }
            whole.withLock { $0.append(isWhole) }
        }
    }

    /// Cards that are all there, the last of them without a picture.
    private func cards(_ language: String, _ numbers: [String], official: Int = 198) throws {
        let id = "\(language)/T1"
        try catalog.store(CatalogSet(id: id, name: "Set", releaseDate: "2023-01-01", official: official, cards: numbers.map {
            SavedCard(id: "\(id)-\($0)", name: "Pineco", number: official > 0 ? "\($0)/\(official)" : $0, setID: "T1", setName: "Set", versions: ["normal"])
        }))
        try catalog.markComplete()
    }

    private func prints(_ language: String, _ numbers: [String], more: Bool = false) async throws {
        _ = try await store.save(.init(cursor: "c", more: more, cards: numbers.map {
            .init(card: "\(language)/T1-\($0)", fingerprints: [Data(repeating: 1, count: FingerprintStore.bytes)])
        }), of: language)
    }

    @Test func nothingToScanWithUntilTheFirstLanguageIsThere() async throws {
        let known = known()
        #expect(known.fetching == KnownCards.Fetching(share: nil))
        try cards("en", ["001", "002", "003", "004"])
        known.came()
        #expect(known.fetching == KnownCards.Fetching(share: 0))
        try await prints("en", ["001"], more: true)
        known.came()
        #expect(known.fetching == KnownCards.Fetching(share: 0.25))
        await known.changed()
        #expect(used.withLock { $0.isEmpty } && known.fetching != nil)

        try await prints("en", ["002", "003", "004"])
        await known.changed()
        #expect(known.fetching == nil && known.coming == ["ja", "zh-tw", "zh-cn"])
        #expect(used.withLock { $0.map(\.languages) } == [["en"]])
    }

    @Test func anotherLanguageIsAddedWhenAllOfItIsThere() async throws {
        try cards("en", ["001"])
        try cards("ja", ["001", "002"], official: 78)
        try await prints("en", ["001"])
        try await prints("ja", ["001"], more: true)
        let known = known()
        #expect(try KnownCards.index(store, catalog)?.languages == ["en"])
        try await prints("ja", ["002"])
        await known.changed()
        let index = try #require(used.withLock { $0.last })
        #expect(index.languages == ["en", "ja"] && known.coming == ["zh-tw", "zh-cn"])
        // What is printed on it the server doesn't say.
        #expect(index.card(id: "ja/T1-002")?.printed == "2/78" && index.card(id: "en/T1-001")?.printed == nil)
        #expect(index.cards.allSatisfy { $0.pictured })
    }

    @Test func theScannerHearsWhenNothingIsOnItsWayAnyMore() async throws {
        let known = known()
        for language in CardLanguage.all {
            try cards(language, ["001"])
            // It has begun to come.
            try await prints(language, [], more: true)
            await known.changed()
            try await prints(language, ["001"])
            #expect(try KnownCards.scannerIndex(store, catalog)?.isWhole == (language == CardLanguage.all.last))
        }
        await known.changed()
        // Nothing at all to scan with came first, and then one more language each time.
        #expect(used.withLock { $0.map(\.languages.count) } == [1, 2, 3, 4])
        #expect(whole.withLock { $0 } == [false, false, false, true])
    }

    @Test func aCardWithoutAPictureAndReplacedPictures() async throws {
        try cards("en", ["001", "002"])
        try await prints("en", ["001"])
        // Its picture is another one now, and the row it had is nobody's.
        _ = try await store.save(.init(cursor: "d", more: false, cards: [
            .init(card: "en/T1-001", fingerprints: [Data(repeating: 2, count: FingerprintStore.bytes)]),
        ]), of: "en")
        let index = try #require(try KnownCards.index(store, catalog))
        #expect(index.card(id: "en/T1-001")?.pictured == true && index.card(id: "en/T1-002")?.pictured == false)
    }

    @Test func withoutRoomForThemItSaysThatTheyAreMissing() {
        #expect(KnownCards(catalog: catalog, store: nil) { _, _ in }.fetching != nil)
    }

    @Test func whyNothingComes() async throws {
        let known = known()
        #expect(known.hindrance == nil)
        known.trouble = { "No network" }
        #expect(known.hindrance == "No network")
        // What the server says comes first.
        store.missing("en")
        #expect(known.hindrance == String(localized: "The server has no cards for the scanner yet."))
        let sample = KnownCards(fetching: .init(serverHasNone: true))
        #expect(sample.hindrance == known.hindrance)
    }

    // MARK: On the scan screen

    @Test func theScanScreenSaysThatTheyAreComing() {
        let model = ScanModel(portfolio: portfolio(), known: KnownCards(fetching: .init(share: 0.5)))
        #expect(model.state == .fetching(.init(share: 0.5)))
        model.receive(ScanUpdate(failure: "broken"))
        #expect(model.state == .failed("broken"))
    }

    @Test func aCardInALanguageThatHasNoneLikeIt() {
        let model = ScanModel(portfolio: portfolio(), known: KnownCards(coming: ["zh-tw"]))
        model.receive(ScanUpdate(present: true, foreign: .japanese))
        #expect(model.state == .otherLanguage(.japanese, coming: false))
        model.receive(ScanUpdate(present: true, foreign: .chinese))
        #expect(model.state == .otherLanguage(.chinese, coming: true))
        model.receive(ScanUpdate(present: true))
        #expect(model.state == .looking)
    }
}
