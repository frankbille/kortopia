import KortopiaKit
import SwiftUI

/// On a phone: the panel at the bottom, which grows to show the list of one side. The seesaw and the totals stay where they are.
struct TradePanel: View {
    let model: ScanModel
    let layout: TradeLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trade: Trade { model.trade }

    @ScaledMetric(relativeTo: .body) private var textScale = 1.0

    /// Larger text needs more, out of what the panel has grown by.
    private var totalHeight: CGFloat { (60 * min(max(textScale, 1), 1.15)).rounded() }
    /// Of the credit under the totals. It takes the place of the room that is there without it, and little more: the latest card needs the rest.
    private static let creditHeight = 15.0
    /// Of the seesaw and the totals, with the room under them.
    private func bottomHeight(_ credited: Bool) -> CGFloat { totalHeight + (credited ? 46 + Self.creditHeight : 56) }

    var body: some View {
        let comparison = trade.comparison
        let open = trade.list
        let frame = open == nil ? layout.panel : layout.drawer
        let choosing = if case .choose = model.state { true } else { false }
        let bottomHeight = bottomHeight(!PriceCredit.of(comparison.ours.sources.union(comparison.theirs.sources)).isEmpty)
        ZStack {
            upper(comparison, open, choosing: choosing, bottomHeight: bottomHeight)
                .frame(width: frame.width, height: frame.height)
                // A list that grows or shrinks never shows over the seesaw and the totals.
                .mask { Rectangle().padding(.bottom, choosing ? 0 : bottomHeight) }
                // Over a bright picture the list must still be read.
                .background(Color(white: 0.08).opacity(open == nil ? 0 : 0.85), in: .rect(cornerRadius: 28))
                .glassEffect(.regular, in: .rect(cornerRadius: 28))
                .position(x: frame.midX, y: frame.midY)
                .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: open == nil)
            // Not a part of what grows, so that the seesaw and the totals stand completely still.
            if !choosing {
                bottom(comparison)
                    .frame(width: layout.panel.width, height: bottomHeight, alignment: .top)
                    .position(x: layout.panel.midX, y: layout.panel.maxY - bottomHeight / 2)
            }
        }
        .accessibilityAction(.escape) { trade.list = nil }
    }

    @ViewBuilder private func upper(_ comparison: Trade.Comparison, _ open: TradeCard.Side?, choosing: Bool, bottomHeight: CGFloat) -> some View {
        if choosing {
            ResultPanel(model: model).dynamicTypeSize(...DynamicTypeSize.xxLarge)
        } else {
            VStack(spacing: 0) {
                if let open {
                    Capsule().fill(.secondary).frame(width: 40, height: 5)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .contentShape(.rect)
                        .gesture(swipe)
                        .accessibilityElement()
                        .accessibilityLabel(Text("Close"))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { trade.list = nil }
                    SideList(trade: trade, side: open, rows: comparison[open].rows)
                        .id(open)
                        // With larger text not even one row and its price would show on a small phone.
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .safeAreaInset(edge: .bottom, spacing: 0) { undoBar }
                        // The undo also goes by itself.
                        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: trade.lastRemoval == nil)
                        .frame(maxHeight: .infinity)
                        .transition(.identity)
                    // The seesaw's weight must not seem to lie on the last row.
                    Divider().padding(.horizontal, 16).padding(.bottom, 8)
                } else {
                    LatestCard(model: model)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .contentShape(.rect)
                        .highPriorityGesture(swipe)
                        .transition(.identity)
                }
            }
            .padding(.bottom, bottomHeight)
        }
    }

    private func bottom(_ comparison: Trade.Comparison) -> some View {
        VStack(spacing: 6) {
            Seesaw(ours: comparison.ours, theirs: comparison.theirs, flat: true).frame(height: 40)
            HStack(spacing: 8) {
                total(.ours, comparison.ours)
                total(.theirs, comparison.theirs)
            }
            .frame(height: totalHeight)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            PriceCredits(sources: comparison.ours.sources.union(comparison.theirs.sources), font: .caption2)
                .dynamicTypeSize(...DynamicTypeSize.large).frame(height: Self.creditHeight)
        }
        .contentShape(.rect)
        .highPriorityGesture(swipe)
    }

    private func total(_ side: TradeCard.Side, _ half: Trade.Comparison.Half) -> some View {
        let open = trade.list == side
        return Button { trade.list = open ? nil : side } label: {
            SideTotal(side: side, half: half, font: .title3.bold(), nameFont: .caption.weight(.semibold), open: open)
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .background(open ? side.color.opacity(0.3) : .white.opacity(0.08), in: .rect(cornerRadius: 18))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(open ? .isSelected : [])
    }

    /// Up opens the side of the latest card, down closes.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20).onEnded { drag in
            let across = abs(drag.translation.width), down = drag.translation.height
            guard abs(down) > max(across, 30) else { return }
            if down > 0 {
                trade.list = nil
            } else if trade.list == nil {
                trade.list = trade.latest?.side ?? .ours
            }
        }
    }

    @ViewBuilder private var undoBar: some View {
        if let removed = trade.lastRemoval {
            HStack(spacing: 12) {
                Text("\(removed.count) cards removed from the list").font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                UndoButton(undo: trade.undoRemoval)
            }
            .padding(.leading, 16)
            .padding([.vertical, .trailing], 8)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .background(Color(white: 0.2), in: .rect(cornerRadius: 24))
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }
}
