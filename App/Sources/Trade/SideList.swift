import KortopiaKit
import SwiftUI

/// The cards of one side, the last scanned or moved at the top.
struct SideList: View {
    let trade: Trade
    let side: TradeCard.Side
    let rows: [Trade.Comparison.Row]
    /// The move buttons at the left, towards the other side. In a phone's list they are at the right, for the thumb.
    var moveFirst = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { scroll in
            List(rows) { row in
                TradeRow(row: row, moveFirst: moveFirst, open: { trade.open(row.id) }, move: { move(row.id) })
                    // The pictures, texts, arrows and separators all keep 16 points from the edges, as the totals do.
                    .listRowInsets(EdgeInsets(top: 7, leading: moveFirst ? 4 : 16, bottom: 7, trailing: moveFirst ? 16 : 4))
                    .listRowBackground(row.id == trade.latestID ? side.color.opacity(0.18) : Color.clear)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in moveFirst ? 12 : 0 }
                    .alignmentGuide(.listRowSeparatorTrailing) { $0.width - (moveFirst ? 0 : 12) }
                    .swipeActions(edge: toOther, allowsFullSwipe: true) {
                        Button { move(row.id) } label: { Label("Move to the other side", systemImage: side.arrow) }
                            .tint(side.other.color)
                    }
                    .swipeActions(edge: toOther == .leading ? .trailing : .leading, allowsFullSwipe: false) {
                        Button(role: .destructive) { remove(row.id) } label: { Label("Remove", systemImage: "trash") }
                    }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            // What is new at the top is shown.
            .onChange(of: rows.first?.card.place) { old, new in
                if let id = rows.first?.id, (new ?? 0) > (old ?? 0) { scroll.scrollTo(id, anchor: .top) }
            }
        }
        .overlay { if rows.isEmpty { EmptySide(color: side.color) } }
        .accessibilityLabel(Text(verbatim: side.name))
    }

    /// Ours is moved by swiping to the right, theirs to the left.
    private var toOther: HorizontalEdge { side == .ours ? .leading : .trailing }

    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.25) }

    private func move(_ id: UUID) { _ = withAnimation(animation) { trade.move(id) } }

    private func remove(_ id: UUID) { _ = withAnimation(animation) { trade.remove(id) } }
}

/// Room for a card, without words.
private struct EmptySide: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(color.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
            .frame(width: 80, height: 112)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
