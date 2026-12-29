import Foundation
import KortopiaKit
import Observation

/// What the settings screen shows of the phone: the room that pictures and scans take, and which cards the scanner knows. Nothing is counted or
/// read before the screen asks for it.
@Observable
final class SettingsModel {
    struct KnownCards: Equatable, Sendable {
        let cards: Int
        let newestSet: String
    }

    /// Nil while they haven't been counted.
    private(set) var pictures: FolderSize?
    private(set) var scans: FolderSize?
    private(set) var deleting = false
    private(set) var known: KnownCards?
    @ObservationIgnored private let store: CardImageStore
    @ObservationIgnored private let scansFolder: URL?
    @ObservationIgnored private let cardData: URL?
    @ObservationIgnored private let deleted: () -> Void
    /// A count that was begun before the latest deletion says nothing any more.
    @ObservationIgnored private var deletions = 0

    /// - Parameter deleted: called when the pictures are gone, for what remembers them.
    init(pictures store: CardImageStore, scans: URL?, cardData: URL?, deleted: @escaping () -> Void) {
        (self.store, scansFolder, self.cardData, self.deleted) = (store, scans, cardData, deleted)
    }

    /// Each as soon as it is there. When the screen is closed meanwhile, what was there before stays.
    func load() async {
        async let pictures: Void = countPictures()
        async let scans: Void = countScans()
        async let known: Void = readCards()
        _ = await (pictures, scans, known)
    }

    /// Goes on when the screen is closed.
    func deletePictures() async {
        guard !deleting else { return }
        deleting = true
        defer { deleting = false }
        deletions += 1
        await store.deleteAll()
        deleted()
        pictures = try? await store.size()
    }

    private func countPictures() async {
        // The deletion counts them when it is done.
        guard !deleting else { return }
        let before = deletions
        guard let size = try? await store.size(), before == deletions else { return }
        pictures = size
    }

    private func countScans() async {
        guard let scansFolder, let size = try? await ScanLog.size(of: scansFolder) else { return }
        scans = size
    }

    /// Once: they are the app's own.
    private func readCards() async {
        guard known == nil, let cardData else { return }
        known = await Task.detached(priority: .utility) { Self.read(cardData) }.value
    }

    /// From the scanner's files, `<language>/<set>.json`. The newest set is the latest released, and of several from one day the largest.
    private nonisolated static func read(_ folder: URL) -> KnownCards? {
        /// Only counted.
        struct Entry: Decodable {}
        struct File: Decodable { let name, releaseDate: String, cards: [Entry] }
        func contents(_ url: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] }
        var cards = 0, newest: File?
        for url in contents(folder).flatMap(contents).filter({ $0.pathExtension == "json" }).sorted(by: { $0.path < $1.path }) {
            autoreleasepool {
                guard let data = try? Data(contentsOf: url), let set = try? JSONDecoder().decode(File.self, from: data) else { return }
                cards += set.cards.count
                if newest.map({ (set.releaseDate, set.cards.count) > ($0.releaseDate, $0.cards.count) }) ?? true { newest = set }
            }
        }
        return newest.map { KnownCards(cards: cards, newestSet: $0.name) }
    }
}
