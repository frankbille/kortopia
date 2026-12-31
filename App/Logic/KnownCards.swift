import CardScanner
import Foundation
import KortopiaKit
import Observation

/// The cards the scanner knows: those of the server, as far as they have come. A language is scanned when all of it is here, as without one of two
/// cards that look alike the other would be taken for it. What is here goes on being used while something newer comes.
@Observable
final class KnownCards {
    struct Fetching: Equatable {
        /// How much of the first language has come. Nil: that can't be said yet.
        var share: Double?
        /// It is up to the server: there is nothing to fetch.
        var serverHasNone = false
    }

    /// Set while there is nothing to scan with.
    private(set) var fetching: Fetching?
    /// The languages that are still on their way.
    private(set) var coming: Set<String> = []

    /// All there is has come.
    var isComplete: Bool { fetching == nil && coming.isEmpty }

    /// Why nothing comes, in words for the user.
    @ObservationIgnored var trouble: () -> String? = { nil }
    /// Why nothing comes, the server's lack of cards before any trouble in getting them.
    var hindrance: String? {
        let serverHasNone = store?.serverHasNone ?? fetching?.serverHasNone ?? false
        return serverHasNone ? String(localized: "The server has no cards for the scanner yet.") : trouble()
    }
    @ObservationIgnored private let catalog: Catalog?
    @ObservationIgnored private let store: FingerprintStore?
    @ObservationIgnored private let use: @Sendable (CardIndex, _ isWhole: Bool) -> Void
    /// Counts what is made, so that an older index never takes the place of a newer one.
    @ObservationIgnored private var latest = 0

    /// - Parameters:
    ///   - store: nil if there is no room for it on the phone. Then there is nothing to scan with.
    ///   - use: gives the scanner another index, and says whether it has all the cards there are.
    init(catalog: Catalog, store: FingerprintStore?, use: @escaping @Sendable (CardIndex, _ isWhole: Bool) -> Void) {
        (self.catalog, self.store, self.use) = (catalog, store, use)
        look()
    }

    /// The sample data, which nothing is scanned with.
    init(fetching: Fetching? = nil, coming: Set<String> = []) {
        (catalog, store, use) = (nil, nil, { _, _ in })
        (self.fetching, self.coming) = (fetching, coming)
    }

    /// Cards or fingerprints are different, or a language has wholly come.
    func changed() async {
        guard let catalog, let store else { return }
        latest += 1
        let made = latest
        let index = await Task.detached(priority: .utility) { try? Self.scannerIndex(store, catalog) }.value
        guard made == latest else { return }
        if let index { use(index.index, index.isWhole) }
        look()
    }

    /// Some more is saved on the phone.
    func came() { if !coming.isEmpty || fetching != nil { look() } }

    private func look() {
        guard let catalog, let store else {
            fetching = Fetching()
            return
        }
        coming = Set(CardLanguage.all.filter { !store.isComplete($0, catalog: catalog) })
        let first = CardLanguage.all[0]
        guard coming.count == CardLanguage.all.count else { return fetching = nil }
        // The number of cards isn't known before they have all come. The fingerprints are most of what is fetched.
        let progress = catalog.isComplete(.cards, language: first) ? store.progress(of: first, catalog: catalog) : nil
        fetching = Fetching(share: progress.flatMap { $0.expected > 0 ? Double($0.come) / Double($0.expected) : nil }, serverHasNone: store.serverHasNone)
    }

    /// Nil: no language has wholly come. It takes some hundredths of a second, so not on the main thread.
    nonisolated static func index(_ store: FingerprintStore, _ catalog: Catalog) throws -> CardIndex? {
        let languages = try store.scannerCards(from: catalog)
        return languages.isEmpty ? nil : try CardIndex(languages.map(CardIndex.Language.init))
    }
}

extension KnownCards {
    /// The index, and whether it has all the cards there are: no language is still on its way. Looked at first, so that one that comes meanwhile
    /// isn't taken for being in it.
    nonisolated static func scannerIndex(_ store: FingerprintStore, _ catalog: Catalog) throws -> (index: CardIndex, isWhole: Bool)? {
        let isWhole = CardLanguage.all.allSatisfy { store.isComplete($0, catalog: catalog) }
        return try index(store, catalog).map { ($0, isWhole) }
    }
}

extension CardIndex.Language {
    nonisolated init(_ part: ScannerCards) {
        // Which card each row of the file belongs to. Rows that were replaced are nobody's.
        var owners = [Int32](repeating: -1, count: part.prints.count / FingerprintStore.bytes)
        var pictured = [Bool](repeating: false, count: part.cards.count)
        for (row, owner) in zip(part.rows, part.rowOwner) {
            owners[Int(row)] = owner
            pictured[Int(owner)] = true
        }
        self.init(language: part.language, cards: zip(part.cards, pictured).map { Card($0, language: part.language, pictured: $1) }, prints: part.prints, owners: owners)
    }
}

private extension Card {
    nonisolated init(_ card: ScannerCards.Entry, language: String, pictured: Bool) {
        let released = card.releaseDate ?? ""
        self.init(id: card.id, name: card.name, number: card.number, setID: card.setID, setName: card.setName, official: card.official, pictured: pictured,
                  printed: card.printed ?? AsianNumber.printed(number: card.number, setID: card.setID, official: card.official, releaseDate: released, language: language),
                  versions: card.versions, reprinted: card.reprinted, stamped: card.stamped, illustrator: card.illustrator,
                  numberOnRight: AsianNumber.isOnRight(releaseDate: released, language: language))
    }
}
