import KortopiaKit
import Observation

/// The server's sets and cards, for the screens. They are read when they are asked for, and again when a sync brought something else.
@Observable
final class CardList {
    let catalog: Catalog
    /// The cards haven't all come yet.
    private(set) var loading: Bool
    private var revision = 0
    @ObservationIgnored private var sets: [String: CatalogSet?] = [:]
    @ObservationIgnored private var masters: [String: MasterSet?] = [:]

    init(catalog: Catalog) {
        self.catalog = catalog
        loading = !catalog.isComplete(.cards)
    }

    /// Nil: the server doesn't have the set, or it hasn't come yet.
    subscript(id: String) -> CatalogSet? {
        _ = revision
        if let known = sets[id] { return known }
        let set = catalog.set(id)
        sets[id] = .some(set)
        return set
    }

    /// Worked out once, and again with other cards. Nil: the master set can't be counted.
    func master(_ id: String) -> MasterSet? {
        let set = self[id]
        if let known = masters[id] { return known }
        let master = set.flatMap(MasterSet.init)
        masters[id] = .some(master)
        return master
    }

    /// After a sync.
    func changed() {
        (sets, masters) = ([:], [:])
        loading = !catalog.isComplete(.cards)
        revision += 1
    }
}
