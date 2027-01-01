import KortopiaKit
import SwiftUI

/// On an iPad: the seesaw and the latest card around the camera, and the two sides.
struct TradeBoard: View {
    let model: ScanModel
    let layout: TradeLayout
    @ScaledMetric(relativeTo: .body) private var questionHeight = 220.0

    var body: some View {
        let trade = model.trade, comparison = trade.comparison
        ZStack {
            Seesaw(ours: comparison.ours, theirs: comparison.theirs)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .placed(layout.balance)
            LatestCard(model: model, tall: layout.kind == .stacked)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .background(Self.card, in: .rect(cornerRadius: 24))
                .placed(layout.latest)
            ForEach(TradeCard.Side.allCases, id: \.self) { side in
                column(side, comparison[side]).placed(side == .ours ? layout.ours : layout.theirs)
            }
            if case .choose = model.state {
                // Over the bottom of the camera and the latest card.
                let height = max(layout.latest.height, min(questionHeight, 264))
                ResultPanel(model: model)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: layout.latest.width, height: height)
                    .background(Color(white: 0.1).opacity(0.85), in: .rect(cornerRadius: 24))
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .position(x: layout.latest.midX, y: layout.latest.maxY - height / 2)
            }
        }
    }

    private static let card = Color(white: 0.11)

    private func column(_ side: TradeCard.Side, _ half: Trade.Comparison.Half) -> some View {
        VStack(spacing: 0) {
            SideTotal(side: side, half: half, font: .title.bold())
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            Divider()
            SideList(trade: model.trade, side: side, rows: half.rows, moveFirst: side == .theirs)
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            if !PriceCredit.of(half.sources).isEmpty {
                PriceCredits(sources: half.sources).dynamicTypeSize(...DynamicTypeSize.accessibility1).padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .background(Self.card)
        .overlay(alignment: .top) { side.color.frame(height: 4) }
        .clipShape(.rect(cornerRadius: 24))
    }
}
