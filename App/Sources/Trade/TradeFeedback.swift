import KortopiaKit
import SwiftUI

/// Haptics and what VoiceOver is told: a card is added, moved or removed, wherever that was done.
struct TradeFeedback: ViewModifier {
    let trade: Trade
    @Environment(\.priceText) private var priceText

    private struct Place: Equatable {
        let id: UUID
        let side: TradeCard.Side
    }

    func body(content: Content) -> some View {
        let places = trade.cards.map { Place(id: $0.id, side: $0.side) }
        content
            .sensoryFeedback(.success, trigger: trade.scans)
            .sensoryFeedback(trigger: places) { old, new in
                let (removed, moved) = changes(old, new)
                return removed > 0 || moved != nil ? .impact : nil
            }
            .onChange(of: trade.scans) { announceScan() }
            .onChange(of: places) { old, new in
                let (removed, moved) = changes(old, new)
                if removed > 0 {
                    announce(String(localized: "\(removed) cards removed from the list"))
                } else if let moved, let row = trade.row(moved) {
                    announce("\(row.card.side.name), \(row.card.card.name)")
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
        announce("\(row.card.side.name), \(card.name), \(card.setName), \(card.number), \(CardCell.spoken(row.worth, known: row.known, priceText))")
    }

    private func announce(_ text: String) { AccessibilityNotification.Announcement(text).post() }
}
