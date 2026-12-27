import KortopiaKit
import SwiftUI

struct CardCell: View {
    let portfolio: Portfolio
    let entry: PortfolioEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            CardImageView(entry.card)
                .overlay(alignment: .topTrailing) {
                    if entry.quantity > 1 {
                        Text(verbatim: "×\(entry.quantity)")
                            .font(.subheadline.bold()).monospacedDigit()
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .glassEffect(.regular, in: .capsule)
                            .padding(6)
                    }
                }
                .padding(.bottom, 4)
            Text(entry.card.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            // A price broken over two lines reads as another price.
            Text(verbatim: value).font(.subheadline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(entry.card.name), \(entry.card.setName), \(detail), \(value)"))
        .accessibilityValue(Text("\(entry.quantity) cards"))
        .accessibilityAddTraits(.isButton)
    }

    private var detail: String {
        guard !["", "normal"].contains(entry.version) else { return entry.card.number }
        return "\(entry.card.number) · \(VersionName.names(entry.card.versions)[entry.version] ?? VersionName.name(entry.version))"
    }

    private var value: String {
        if let value = portfolio.value(of: entry) { return PriceText.euro(value) }
        guard let usd = portfolio.prices[entry.card.id]?.usdValue(for: entry.version) else { return PriceText.none }
        return PriceText.amount(VersionPrice(version: entry.version, usd: usd * Double(entry.quantity))) ?? PriceText.none
    }
}
