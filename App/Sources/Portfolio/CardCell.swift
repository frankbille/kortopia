import KortopiaKit
import SwiftUI

/// A card in a grid: its picture, its name, a line about it and what it is worth.
struct CardCell: View {
    let card: SavedCard
    let detail: String
    let value: String
    /// Copies, shown on the picture when there are several.
    var quantity = 0
    /// A checkmark on the picture, where cards that we don't have are shown too.
    var checked = false
    /// A card that we don't have.
    var dimmed = false
    /// What VoiceOver says: the card, and then how many we have.
    let spoken: String
    let state: Text
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Wider cards with the largest text sizes, so that names and prices have room.
    static func columns(_ typeSize: DynamicTypeSize) -> [GridItem] {
        let width: (min: CGFloat, max: CGFloat) = typeSize.isAccessibilitySize ? (260, 340) : (150, 220)
        return [GridItem(.adaptive(minimum: width.min, maximum: width.max), spacing: 14, alignment: .top)]
    }

    /// The number, and the version when it isn't the ordinary one.
    static func detail(_ card: SavedCard, version: String) -> String {
        guard !["", "normal"].contains(version) else { return card.number }
        return "\(card.number) · \(VersionName.names(card.versions)[version] ?? VersionName.name(version))"
    }

    /// - Parameter known: false when the prices haven't come yet.
    static func value(_ euro: Double?, known: Bool) -> String { euro.map { PriceText.euro($0) } ?? (known ? PriceText.none : PriceText.unknown) }

    static func value(of entry: PortfolioEntry, in portfolio: Portfolio) -> String {
        value(portfolio.value(of: entry), known: portfolio.prices[entry.card.id] != nil)
    }

    /// "–" says nothing when it is read aloud.
    static func spoken(_ value: String) -> String { value == PriceText.unknown ? String(localized: "Price not fetched yet") : value }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            CardImageView(card)
                .opacity(dimmed ? 0.4 : 1)
                .overlay(alignment: .topTrailing) {
                    if checked || quantity > 1 { badge }
                }
                .padding(.bottom, 4)
            Text(card.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            // A price broken over two lines reads as another price.
            Text(verbatim: value).font(.subheadline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityValue(state)
        .accessibilityAddTraits(.isButton)
    }

    private var badge: some View {
        HStack(spacing: 4) {
            if checked { Image(systemName: "checkmark") }
            if quantity > 1 { Text(verbatim: "×\(quantity)") }
        }
        .font(.subheadline.bold()).monospacedDigit()
        .padding(.horizontal, 9).padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
        .padding(6)
    }
}

extension CardCell {
    /// An entry of the portfolio.
    init(portfolio: Portfolio, entry: PortfolioEntry) {
        let detail = Self.detail(entry.card, version: entry.version), value = Self.value(of: entry, in: portfolio)
        self.init(card: entry.card, detail: detail, value: value, quantity: entry.quantity,
                  spoken: "\(entry.card.name), \(entry.card.setName), \(detail), \(Self.spoken(value))", state: Text("\(entry.quantity) cards"))
    }
}
