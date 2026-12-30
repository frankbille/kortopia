import SwiftUI

/// What some cards are worth in all, and under it how many are counted.
struct ValueSummary: View {
    let totals: Portfolio.Totals
    let font: Font
    let counted: Text
    @Environment(\.priceText) private var priceText

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: priceText.euro(totals.value)).font(font).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
            // Side by side, or under each other with large text.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    counted.lineLimit(1)
                    if totals.unpriced > 0 {
                        Text(verbatim: "·")
                        unpriced.lineLimit(1)
                    }
                }
                VStack(alignment: .leading) {
                    counted
                    if totals.unpriced > 0 { unpriced }
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var unpriced: Text { Text("\(totals.unpriced) without a price") }
}
