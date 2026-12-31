import KortopiaKit
import SwiftUI

/// A card, large, with its versions and prices, and room for something under them.
struct CardPreview<Footer: View>: View {
    let portfolio: Portfolio
    let card: SavedCard
    @Binding var version: String
    /// The versions that have copies added from the scan it is opened from.
    var added: Set<String> = []
    /// The prices to show for as long as the view is open, so that no chip changes its width. Nil: the latest.
    var prices: CardPrices?? = nil
    /// Also of an English card: it is compared with cards in other languages.
    var namesLanguage = false
    @ViewBuilder let footer: Footer
    @ScaledMetric(relativeTo: .body) private var chipHeight = 46.0
    @Environment(\.dismiss) private var dismiss

    /// On an iPad the text and what is under it line up under the picture.
    private var textWidth: CGFloat { 560 }

    var body: some View {
        NavigationStack {
            // The footer has a place of its own: nothing scrolls under it.
            VStack(spacing: 0) {
                PictureAndDetails(textWidth: textWidth) { picture } details: { details }
                footer
                    .frame(maxWidth: textWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
        .presentationSizing(.page)
        .saveFailedAlert(portfolio)
    }

    private var picture: some View {
        CardImageView(card, size: .large)
            .shadow(radius: 8, y: 4)
    }

    private var details: some View {
        let prices = prices ?? portfolio.prices[card.id]
        let owned = portfolio.owned(card.id).values.reduce(0, +)
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text.name(of: card).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(verbatim: "\(namesLanguage ? card.setLabelWithLanguage : card.setLabel) · \(card.number)").font(.subheadline).foregroundStyle(.secondary)
            }
            if owned > 0 { Text("You have \(owned)").font(.footnote.weight(.semibold)) }
            VersionChips(versions: card.versions, version: version, prices: prices, height: chipHeight, added: added) { version = $0 }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A large picture with what there is to say about it, under it or beside it.
struct PictureAndDetails<Picture: View, Details: View>: View {
    let textWidth: CGFloat
    @ViewBuilder let picture: Picture
    @ViewBuilder let details: Details
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geometry in
            // Side by side only where both sides are wide enough: not on a phone with a tall footer.
            if geometry.size.width > max(geometry.size.height, 500) {
                HStack(spacing: 0) {
                    picture.padding(20).frame(width: geometry.size.width * 0.45)
                    ScrollView { details.padding(20) }
                }
            } else {
                // The picture gets the height the details leave; with large text they scroll together.
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 16) {
                        picture.frame(minHeight: 280, idealHeight: 280, maxHeight: .infinity)
                        details.frame(maxWidth: textWidth)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    ScrollView {
                        VStack(spacing: 16) {
                            // Smaller with very large text, so that the price of most cards shows without scrolling.
                            picture.frame(height: typeSize.isAccessibilitySize ? geometry.size.height * 0.35
                                // With a tall footer the versions still show.
                                : min(geometry.size.height * 0.6, max(geometry.size.height - 210, 180)))
                            details.frame(maxWidth: textWidth)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                    }
                }
            }
        }
    }
}
