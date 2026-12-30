import KortopiaKit
import SwiftUI

/// After confirming: what was done, with the way back.
struct TradeDone: View {
    let trade: Trade
    let plan: TradePlan
    let username: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            // In the middle of the sheet, which keeps its size; with large text it scrolls.
            GeometryReader { geometry in
                ScrollView { summary.padding(16).frame(maxWidth: .infinity, minHeight: geometry.size.height) }
                    .scrollBounceBehavior(.basedOnSize)
            }
            buttons
        }
    }

    private var summary: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(.green).accessibilityHidden(true)
            Text("Portfolio updated").font(.title2.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            layout {
                TradeReviewHeader(side: .ours, count: plan.taking.count, username: username)
                TradeReviewHeader(side: .theirs, count: plan.theirs.count, username: username)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 560)
            if plan.missing > 0 {
                Label("\(plan.missing) cards weren't taken out", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button("Keep scanning") { trade.closeReview() }
                .buttonStyle(AddButtonStyle())
            Button { _ = withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { trade.undoFinished() } } label: {
                Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.titleAndIcon).font(.headline).frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .frame(maxWidth: 400)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}
