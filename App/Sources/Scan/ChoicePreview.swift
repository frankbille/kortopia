import CardScanner
import SwiftUI

/// One of the offered cards, large, to compare with the card in the hand. Only adding it here chooses it.
struct ChoicePreview: View {
    /// On an iPad the text and the button line up under the picture.
    private static let textWidth = 560.0
    let model: ScanModel
    let card: Card
    @State private var version: String
    @ScaledMetric(relativeTo: .body) private var chipHeight = 46.0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: ScanModel, card: Card) {
        (self.model, self.card) = (model, card)
        _version = State(initialValue: card.versions.first ?? "")
    }

    var body: some View {
        NavigationStack {
            // The button has a place of its own: nothing scrolls under it.
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    if geometry.size.width > geometry.size.height {
                        HStack(spacing: 0) {
                            picture.padding(20).frame(width: geometry.size.width * 0.45)
                            ScrollView { details.padding(20) }
                        }
                    } else {
                        // The picture gets the height the details leave; with large text they scroll together.
                        ViewThatFits(in: .vertical) {
                            VStack(spacing: 16) {
                                picture.frame(minHeight: 280, idealHeight: 280, maxHeight: .infinity)
                                details.frame(maxWidth: Self.textWidth)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(20)
                            ScrollView {
                                VStack(spacing: 16) {
                                    // Smaller with very large text, so that the price of most cards shows without scrolling.
                                    picture.frame(height: geometry.size.height * (typeSize.isAccessibilitySize ? 0.35 : 0.6))
                                    details.frame(maxWidth: Self.textWidth)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(20)
                            }
                        }
                    }
                }
                addButton
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
        .presentationSizing(.page)
        .saveFailedAlert(model.portfolio)
    }

    private var picture: some View {
        CardImageView(card, size: .high)
            .shadow(radius: 8, y: 4)
    }

    private var details: some View {
        let prices = model.portfolio.prices[card.id]
        let owned = model.portfolio.owned(card.id).values.reduce(0, +)
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(verbatim: "\(card.setName) · \(card.displayNumber)").font(.subheadline).foregroundStyle(.secondary)
            }
            if owned > 0 { Text("You have \(owned)").font(.footnote.weight(.semibold)) }
            if let both = PriceText.uncertain(prices?.prices.first { $0.version == version }) {
                Text("Uncertain price: \(both.cardmarket) or \(both.tcgplayer)").font(.caption).foregroundStyle(.orange)
            }
            VersionChips(card: card, version: version, prices: prices, height: chipHeight) { version = $0 }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addButton: some View {
        Button { model.addPreviewed(version: version) } label: {
            Group {
                if model.portfolio.available {
                    Label("Add", systemImage: "plus")
                } else {
                    PortfolioUnavailableLabel()
                }
            }
            .font(.headline)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .foregroundStyle(model.portfolio.available ? AnyShapeStyle(.black) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!model.portfolio.available)
        .frame(maxWidth: Self.textWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}
