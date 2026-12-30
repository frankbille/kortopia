import Foundation
import KortopiaKit
import Observation

/// What the settings screen shows of the phone: the room that pictures and scans take, and which cards the scanner knows. Nothing is counted or
/// read before the screen asks for it.
@Observable
final class SettingsModel {
    struct Summary: Equatable, Sendable {
        let cards: Int
        let newestSet: String
    }

    /// Nil while they haven't been counted.
    private(set) var pictures: FolderSize?
    private(set) var scans: FolderSize?
    private(set) var deleting = false
    private(set) var known: Summary?
    @ObservationIgnored private let store: CardImageStore
    @ObservationIgnored private let scansFolder: URL?
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let deleted: () -> Void
    /// A count that was begun before the latest deletion says nothing any more.
    @ObservationIgnored private var deletions = 0

    /// - Parameter deleted: called when the pictures are gone, for what remembers them.
    init(pictures store: CardImageStore, scans: URL?, catalog: Catalog, deleted: @escaping () -> Void) {
        (self.store, scansFolder, self.catalog, self.deleted) = (store, scans, catalog, deleted)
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

    private func readCards() async {
        guard let (cards, newestSet) = await catalog.summary(), let newestSet else { return }
        known = Summary(cards: cards, newestSet: newestSet)
    }
}
