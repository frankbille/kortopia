import Foundation
import KortopiaKit

/// What finishing the trade does to the portfolio.
struct TradePlan: Equatable {
    /// Why one of our cards can't be taken out.
    enum Missing: Hashable {
        /// The card isn't in the portfolio at all.
        case none
        /// Only in these versions, in the card's order.
        case otherVersions([String])
        /// So many of this version, and other cards of the trade take them all.
        case tooFew(Int)
    }

    enum Fate: Hashable {
        case out(TradedCopy)
        case missing(Missing)
    }

    /// One of our cards.
    struct Out: Equatable {
        let card: TradeCard
        let fate: Fate

        /// In the portfolio in another condition than in the comparison.
        var differs: Bool {
            if case .out(let copy) = fate { copy.condition != card.condition } else { false }
        }
    }

    /// Equal cards of one side.
    struct Row: Equatable, Identifiable {
        /// The first of them.
        let card: TradeCard
        let count: Int
        /// Nil: they come in.
        let fate: Fate?

        var id: UUID { card.id }
        /// What is shown: for a copy that goes out, what it has in the portfolio.
        var condition: String {
            if case .out(let copy) = fate { copy.condition } else { card.condition }
        }
        var differs: Bool { condition != card.condition }
    }

    /// Ours, in the comparison's order.
    let ours: [Out]
    /// Those that come in, in the same order.
    let theirs: [TradeCard]

    init(cards: [TradeCard], entries: [PortfolioEntry]) {
        let cards = cards.sorted { $0.place > $1.place }
        let mine = cards.filter { $0.side == .ours }
        theirs = cards.filter { $0.side == .theirs }

        // The copies of the cards in question, newest first.
        let ids = Set(mine.map(\.card.id))
        var owned: [PortfolioEntry.ID: [PortfolioCopy]] = [:], versions: [String: Set<String>] = [:]
        for entry in entries where ids.contains(entry.card.id) {
            owned[entry.id, default: []] += entry.copies
            versions[entry.card.id, default: []].insert(entry.version)
        }

        var free = owned.mapValues { $0.sorted { $0.isNewer(than: $1) } }
        var taken: [UUID: PortfolioCopy] = [:]
        /// All cards get their turn before the next step, so that one card's second best is never another card's best.
        func step(_ choose: (TradeCard, [PortfolioCopy]) -> PortfolioCopy?) {
            for card in mine where taken[card.id] == nil {
                let key = PortfolioEntry.ID(cardID: card.card.id, version: card.version)
                guard let copy = choose(card, free[key] ?? []) else { continue }
                taken[card.id] = copy
                free[key]!.removeAll { $0.id == copy.id }
            }
        }
        // The copy it means.
        step { card, free in free.first { $0.id == card.copy && $0.condition == card.condition } }
        // Another one like it.
        step { card, free in free.first { $0.condition == card.condition } }
        // One in another condition: one that nobody has said anything about, else one of those there are most of.
        step { _, free in
            if let unset = free.first(where: { $0.condition.isEmpty }) { return unset }
            let counts = free.reduce(into: [String: Int]()) { $0[$1.condition, default: 0] += 1 }
            let most = counts.values.max()
            return free.first { counts[$0.condition] == most }
        }

        ours = mine.map { card in
            if let copy = taken[card.id] {
                return Out(card: card, fate: .out(TradedCopy(id: copy.id, cardID: card.card.id, version: card.version, condition: copy.condition)))
            }
            let have = versions[card.card.id] ?? []
            let missing: Missing
            if have.isEmpty {
                missing = .none
            } else if have.contains(card.version) {
                missing = .tooFew(owned[.init(cardID: card.card.id, version: card.version)]?.count ?? 0)
            } else {
                // The card's order, and after those any that it doesn't list.
                missing = .otherVersions(card.card.versions.filter(have.contains) + have.subtracting(card.card.versions).sorted())
            }
            return Out(card: card, fate: .missing(missing))
        }
    }

    var taking: [TradedCopy] {
        ours.compactMap { if case .out(let copy) = $0.fate { copy } else { nil } }
    }

    /// Cards on our side that the portfolio doesn't have.
    var missing: Int { ours.count - taking.count }

    /// Nothing goes out and nothing comes in.
    var changesNothing: Bool { taking.isEmpty && theirs.isEmpty }

    /// What needs attention first: missing, then those in another condition, then the rest, each in the comparison's order.
    var outRows: [Row] {
        let rows = Self.rows(ours.map { ($0.card, $0.fate) })
        func rank(_ row: Row) -> Int {
            if case .missing = row.fate { 0 } else if row.differs { 1 } else { 2 }
        }
        return (0...2).flatMap { wanted in rows.filter { rank($0) == wanted } }
    }

    var inRows: [Row] { Self.rows(theirs.map { ($0, nil) }) }

    /// Cards that look the same in a row, each row where its first card is.
    private static func rows(_ cards: [(card: TradeCard, fate: Fate?)]) -> [Row] {
        struct Key: Hashable {
            let cardID, version, condition: String
            let numberOnly: Bool
            /// The copies themselves differ; what is shown about them doesn't.
            let copyCondition: String?
            let missing: Missing?
        }
        var order: [Key] = [], found: [Key: (card: TradeCard, count: Int, fate: Fate?)] = [:]
        for (card, fate) in cards {
            var copyCondition: String?, missing: Missing?
            switch fate {
            case .out(let copy): copyCondition = copy.condition
            case .missing(let why): missing = why
            case nil: break
            }
            let key = Key(cardID: card.card.id, version: card.version, condition: card.condition, numberOnly: card.numberOnly,
                          copyCondition: copyCondition, missing: missing)
            if found[key] == nil {
                order.append(key)
                found[key] = (card, 1, fate)
            } else {
                found[key]!.count += 1
            }
        }
        return order.map { Row(card: found[$0]!.card, count: found[$0]!.count, fate: found[$0]!.fate) }
    }
}
