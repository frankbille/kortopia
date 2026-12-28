import CardScanner
import Observation

/// The scanner's card list, for the other screens. The scanner loads it, once.
@Observable
final class CardList {
    private(set) var loading = true
    private var sets: [String: CardSetInfo] = [:]

    /// Nil: the cards couldn't be loaded.
    func loaded(_ sets: [CardSetInfo]?) {
        self.sets = Dictionary((sets ?? []).map { ($0.id, $0) }) { a, _ in a }
        loading = false
    }

    subscript(id: String) -> CardSetInfo? { sets[id] }
}
