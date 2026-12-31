import KortopiaKit
import SwiftUI

/// Haptics and what VoiceOver is told: a card is added, moved or removed, or the trade finished or undone, wherever that was done.
struct TradeFeedback: ViewModifier {
    let trade: Trade
    @Environment(\.priceText) private var priceText
    @Environment(\.gradings) private var gradings

    private struct Place: Equatable {
        let id: UUID
        let side: TradeCard.Side
    }

    private struct Ending: Equatable {
        let finished: Bool
        let scans: Int
        /// Gone without a scan, and the cards are back.
        func undone(by new: Ending, cards: [TradeCard]) -> Bool { finished && !new.finished && scans == new.scans && !cards.isEmpty }
    }

    func body(content: Content) -> some View {
        let ending = Ending(finished: trade.finished != nil, scans: trade.scans)
        let places = trade.cards.map { Place(id: $0.id, side: $0.side) }
        content
            .sensoryFeedback(.success, trigger: trade.scans)
            .sensoryFeedback(trigger: places) { old, new in
                let (removed, moved) = changes(old, new)
                // All cards go when the trade is finished, which has its own.
                return (removed > 0 && trade.finished == nil) || moved != nil ? .impact : nil
            }
            .sensoryFeedback(trigger: ending) { old, new in
                if !old.finished, new.finished { return .success }
                return old.undone(by: new, cards: trade.cards) ? .impact : nil
            }
            .onChange(of: ending) { old, new in
                if !old.finished, new.finished, let plan = trade.finished?.plan {
                    announceFinished(plan)
                } else if old.undone(by: new, cards: trade.cards) {
                    announce(AttributedString(localized: "Undone"))
                }
            }
            .onChange(of: trade.scans) { announceScan() }
            .onChange(of: places) { old, new in
                let (removed, moved) = changes(old, new)
                if removed > 0 {
                    guard trade.finished == nil else { return }
                    // Only cancelling removes cards and leaves the mode.
                    announce(trade.isOn ? AttributedString(localized: "\(removed) cards removed from the list")
                             : AttributedString(localized: "Trade cancelled"))
                } else if let moved, let row = trade.row(moved) {
                    announce(CardLabel.list([AttributedString(row.card.side.name), row.card.card.spokenName]))
                }
            }
    }

    private func changes(_ old: [Place], _ new: [Place]) -> (removed: Int, moved: UUID?) {
        let now = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0.side) })
        return (old.count { now[$0.id] == nil }, old.first { now[$0.id] != nil && now[$0.id] != $0.side }?.id)
    }

    private func announceScan() {
        guard let id = trade.latestID, let row = trade.row(id) else { return }
        let card = row.card.card
        let slab = row.card.grading.map { [gradings.name($0)] } ?? []
        let ungraded = row.card.grading != nil && row.worth != nil ? [String(localized: "as ungraded")] : []
        announce(CardLabel.list([AttributedString(row.card.side.name), card.spokenName]
            + ([card.setLabel, card.number] + slab + [CardCell.spoken(row.worth, known: row.known, priceText)] + ungraded).map { AttributedString($0) }))
    }

    private func announceFinished(_ plan: TradePlan) {
        let out = "\(String(localized: "\(plan.taking.count) cards")) \(String(localized: "out of your portfolio"))"
        let into = "\(String(localized: "\(plan.theirs.count) cards")) \(String(localized: "into your portfolio"))"
        announce(AttributedString("\(String(localized: "Portfolio updated")), \(out), \(into)"))
    }

    private func announce(_ text: AttributedString) { AccessibilityNotification.Announcement(text).post() }
}
