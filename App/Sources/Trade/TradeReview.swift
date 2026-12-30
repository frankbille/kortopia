import KortopiaKit
import SwiftUI

/// The sheet after Done: what finishing the trade does to the portfolio, to be looked over, and then that it has been done.
struct TradeReview: View {
    let trade: Trade
    let portfolio: Portfolio
    let username: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Page: Equatable { case overview(TradePlan), done(TradePlan) }
    /// What was shown last, which stays while the sheet goes away.
    @State private var last: Page?
    @State private var width: CGFloat = 0

    private var page: Page? { trade.plan.map(Page.overview) ?? trade.finished.map { .done($0.plan) } }

    var body: some View {
        let shown = page ?? last
        NavigationStack {
            Group {
                switch shown {
                case .overview(let plan): overview(plan)
                case .done(let plan): TradeDone(trade: trade, plan: plan, username: username)
                case nil: Color.clear
                }
            }
            .navigationTitle(isOverview(shown) ? Text("Update portfolio?") : Text(verbatim: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(role: .close) { trade.closeReview() } } }
        }
        .accessibilityAction(.escape) { trade.closeReview() }
        .presentationSizing(WideSheet())
        .saveFailedAlert(portfolio)
        .onChange(of: page, initial: true) { if let page { last = page } }
        .onChange(of: trade.plan) {
            if trade.planChanged { AccessibilityNotification.Announcement(String(localized: "Your portfolio has just changed. Check again.")).post() }
        }
    }

    private func isOverview(_ page: Page?) -> Bool { if case .overview = page { true } else { false } }

    /// Ours left and theirs right on every width. With very large text one is under the other.
    @ViewBuilder private func overview(_ plan: TradePlan) -> some View {
        VStack(spacing: 8) {
            if trade.planChanged { notice("arrow.triangle.2.circlepath", Text("Your portfolio has just changed. Check again.")) }
            if trade.waiting { notice("icloud.slash", Text("Your cards haven't come yet")) }
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(TradeCard.Side.allCases, id: \.self) { side in
                            header(side, plan)
                            column(side, plan)
                        }
                    }
                    .padding(.bottom, 8)
                }
            } else {
                HStack(spacing: 8) { ForEach(TradeCard.Side.allCases, id: \.self) { header($0, plan) } }
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    HStack(alignment: .top, spacing: 8) { ForEach(TradeCard.Side.allCases, id: \.self) { column($0, plan) } }
                        .padding(.bottom, 8)
                }
            }
            footer(plan)
        }
        .padding(.horizontal, 12)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func notice(_ symbol: String, _ text: Text) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            text.fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .combine)
    }

    private func header(_ side: TradeCard.Side, _ plan: TradePlan) -> some View {
        TradeReviewHeader(side: side, count: side == .ours ? plan.taking.count : plan.theirs.count, username: username)
    }

    private func column(_ side: TradeCard.Side, _ plan: TradePlan) -> some View {
        TradeReviewColumn(rows: side == .ours ? plan.outRows : plan.inRows)
            .frame(maxWidth: .infinity, alignment: .top)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(verbatim: side.name))
    }

    /// One line on a wide sheet, where the cards need the height.
    private func footer(_ plan: TradePlan) -> some View {
        let wide = width > 700
        let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 2))
        return layout {
            if wide { leave }
            Button { _ = withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { trade.finish(plan) } } label: {
                if portfolio.available { Text("Update portfolio") } else { PortfolioUnavailableLabel() }
            }
            .buttonStyle(AddButtonStyle())
            .disabled(!portfolio.available || plan.changesNothing || trade.waiting)
            if !wide { leave }
        }
        .frame(maxWidth: wide ? 760 : 560)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 8)
        .padding(.bottom, wide ? 12 : 4)
    }

    private var leave: some View {
        Button { trade.clear() } label: {
            Text("Finish without changing it").font(.subheadline).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.borderless)
    }
}

/// Wider than a page, so that 15 cards on each side fit an iPad in landscape. Never larger than the window.
private struct WideSheet: PresentationSizing {
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: 1100, height: 900)
    }
}
