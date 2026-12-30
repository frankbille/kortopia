import Foundation
import Testing
@testable import KortopiaKit

/// How long the app waits for its cards at start, with as many invented ones as there are. Not part of the tests:
///
///     KORTOPIA_MEASURE=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KortopiaKit --filter ScannerCardsSpeed
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KORTOPIA_MEASURE"] != nil))
struct ScannerCardsSpeed {
    @Test func readingAllAtStart() async throws {
        let folder = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sizes = ["en": 21_400, "ja": 11_000, "zh-tw": 6_000, "zh-cn": 4_200]
        do {
            let catalog = try Catalog(folder: folder), store = try FingerprintStore(folder: folder, method: "test1")
            for (language, count) in sizes {
                let ids = (0..<count).map { String(format: "\(language)/set%03d-%03d", $0 / 150, $0 % 150 + 1) }
                for start in stride(from: 0, to: count, by: 1000) {
                    let page = ids[start..<min(start + 1000, count)]
                    let sets = Set(page.map { String($0.dropLast(4)) })
                    _ = try await CardFeed(catalog: catalog, languages: [language]).save(.init(
                        cursor: "c", more: start + 1000 < count,
                        sets: sets.map { .init(id: $0, name: "Moss Hollow", releaseDate: "2030-0\(($0.last!.wholeNumberValue! % 9) + 1)-01", official: 150) },
                        cards: page.map { id in
                            .init(id: id, set: String(id.dropLast(4)), name: "Pebblit", number: String(id.suffix(3)), versions: ["normal", "reverse"],
                                  images: .init(small: "1f0a9c3e5b7d", large: "77c1d2e3f405"), printed: "\(id.suffix(3))/150", illustrator: "A Person With A Name",
                                  reprinted: false, stamped: false)
                        }, removedSets: [], removedCards: []))
                }
                for start in stride(from: 0, to: count, by: 500) {
                    _ = try await store.save(.init(cursor: "f", more: start + 500 < count, cards: ids[start..<min(start + 500, count)].map {
                        .init(card: $0, fingerprints: [Data(repeating: 1, count: FingerprintStore.bytes)])
                    }), of: language)
                }
            }
            catalog.close()
            store.close()
        }
        let clock = ContinuousClock()
        var times: [Duration] = []
        for _ in 0..<10 {
            var found: [ScannerCards] = []
            var opened: (Catalog, FingerprintStore)?
            times.append(try clock.measure {
                let catalog = try Catalog(folder: folder), store = try FingerprintStore(folder: folder, method: "test1")
                found = try store.scannerCards(from: catalog)
                opened = (catalog, store)
            })
            #expect(found.map(\.cards.count).reduce(0, +) == 42_600 && found.map(\.rows.count).reduce(0, +) == 42_600)
            opened?.0.close()
            opened?.1.close()
        }
        let catalog = try Catalog(folder: folder), store = try FingerprintStore(folder: folder, method: "test1")
        let progress = clock.measure { _ = store.progress(of: "en", catalog: catalog) }
        times.sort()
        print("All 42,600 cards, databases opened: \(times[0]) at best, \(times[5]) in the middle, \(times[9]) at worst. Progress of English: \(progress)")
    }
}
