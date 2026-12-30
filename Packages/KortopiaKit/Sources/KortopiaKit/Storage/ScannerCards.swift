import Foundation
import GRDB
import os

/// Everything the scanner needs of one language's cards.
public struct ScannerCards: Sendable {
    public struct Entry: Hashable, Sendable {
        /// Language + "/" + source id.
        public let id: String
        /// Without the language.
        public let setID: String
        public let setName: String
        /// Printed set size, or 0 if the set doesn't print one.
        public let official: Int
        public let releaseDate: String?
        public let name: String
        /// In the set, without the set's size.
        public let number: String
        /// As the text on the card is read.
        public let printed: String?
        /// The most common first.
        public let versions: [String]
        public let illustrator: String?
        /// Another card has the same artwork.
        public let reprinted: Bool
        /// Carries an anniversary stamp.
        public let stamped: Bool
    }

    public let language: String
    /// By the set's release date, then the set, then the card's id.
    public let cards: [Entry]
    /// Fingerprints of `FingerprintStore.bytes` each, mapped from the file. Not all of them are in use: see `rows`.
    public let prints: Data
    /// The places in `prints` that belong to a card, in the order of the cards.
    public let rows: [Int32]
    /// For each of `rows`, the index of its card in `cards`.
    public let rowOwner: [Int32]
}

extension FingerprintStore {
    /// The languages that have wholly come, in the order asked. It reads them side by side, as the scanner waits for this at start:
    /// not to be called on the main thread.
    public func scannerCards(from catalog: Catalog, languages: [String] = CardLanguage.all) throws -> [ScannerCards] {
        let found = OSAllocatedUnfairLock(initialState: [Int: Result<ScannerCards?, any Error>]())
        DispatchQueue.concurrentPerform(iterations: languages.count) { index in
            let result = Result { try scannerCards(from: catalog, of: languages[index]) }
            found.withLock { $0[index] = result }
        }
        let results = found.withLock { $0 }
        return try languages.indices.compactMap { try results[$0]!.get() }
    }

    private func scannerCards(from catalog: Catalog, of language: String) throws -> ScannerCards? {
        guard isComplete(language, catalog: catalog) else { return nil }
        // Tidying up may replace the file between reading its name and mapping it: then what is saved now is read.
        var saved = try savedRows(of: language)
        var prints = map(saved.file)
        for _ in 0..<2 where prints == nil {
            saved = try savedRows(of: language)
            prints = map(saved.file)
        }
        guard let prints else { throw CocoaError(.fileReadNoSuchFile) }
        let cards = try catalog.scannerEntries(of: language)
        // None on the server: there is nothing to scan.
        guard !cards.isEmpty else { return nil }

        var places: [String: [Int32]] = Dictionary(minimumCapacity: saved.rows.count)
        for (card, row) in saved.rows { places[card, default: []].append(row) }
        var rows: [Int32] = [], owners: [Int32] = []
        rows.reserveCapacity(saved.rows.count)
        owners.reserveCapacity(saved.rows.count)
        for (index, card) in cards.enumerated() {
            for row in places[card.id] ?? [] {
                rows.append(row)
                owners.append(Int32(index))
            }
        }
        return ScannerCards(language: language, cards: cards, prints: prints, rows: rows, rowOwner: owners)
    }

    /// The file and whose its rows are, as of one moment.
    private func savedRows(of language: String) throws -> (file: String?, rows: [(String, Int32)]) {
        let ids = CardLanguage.ids(of: language)
        return try db.read { db in
            let file = try String.fetchOne(db, sql: "SELECT name FROM file WHERE language = ?", arguments: [language])
            let cursor = try Row.fetchCursor(db.cachedStatement(sql: "SELECT cardID, row FROM print WHERE cardID >= ? AND cardID < ? ORDER BY cardID, place"),
                                             arguments: [ids.from, ids.below])
            var rows: [(String, Int32)] = []
            while let row = try cursor.next() { rows.append((row[0], row[1])) }
            return (file, rows)
        }
    }

    private func map(_ file: String?) -> Data? {
        guard let file else { return Data() }
        return try? Data(contentsOf: folder.appending(path: file), options: .alwaysMapped)
    }
}

private extension Catalog {
    func scannerEntries(of language: String) throws -> [ScannerCards.Entry] {
        let ids = CardLanguage.ids(of: language)
        return try db.read { db in
            // The sets once, in the order the cards are to be in.
            var sets: [String: (place: Int, id: String, name: String, official: Int, releaseDate: String?)] = [:]
            let found = try Row.fetchAll(db, sql: "SELECT id, name, official, releaseDate FROM cardSet WHERE id >= ? AND id < ? ORDER BY releaseDate, id",
                                         arguments: [ids.from, ids.below])
            for row in found {
                let id: String = row[0]
                sets[id] = (sets.count, String(id.dropFirst(ids.from.count)), row[1], row[2], row[3])
            }
            var bySet = Array(repeating: [ScannerCards.Entry](), count: sets.count)
            // A card can have come before its set.
            var without: [ScannerCards.Entry] = []
            // Few different lists of versions are there, so each is only decoded once.
            var lists: [String: [String]] = [:]
            let cursor = try Row.fetchCursor(db.cachedStatement(sql: """
                SELECT id, setID, name, number, printed, versions, illustrator, reprinted, stamped FROM card WHERE id >= ? AND id < ? ORDER BY id
                """), arguments: [ids.from, ids.below])
            while let row = try cursor.next() {
                let setID: String = row[1], text: String = row[5]
                let versions = lists[text] ?? (try? JSONDecoder().decode([String].self, from: Data(text.utf8))) ?? []
                lists[text] = versions
                let set = sets[setID]
                let short = set?.id ?? String(setID.dropFirst(ids.from.count))
                let entry = ScannerCards.Entry(id: row[0], setID: short, setName: set?.name ?? short, official: set?.official ?? 0,
                                               releaseDate: set?.releaseDate, name: row[2], number: row[3], printed: row[4], versions: versions,
                                               illustrator: row[6], reprinted: row[7], stamped: row[8])
                if let set { bySet[set.place].append(entry) } else { without.append(entry) }
            }
            return without + bySet.joined()
        }
    }
}
