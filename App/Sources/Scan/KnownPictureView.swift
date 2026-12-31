import CardScanner
import SwiftUI

/// A card that has the picture of the one in the hand, large. It isn't that card, so there is no price and nothing to add.
struct KnownPictureView: View {
    let card: Card
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PictureAndDetails(textWidth: 560) {
                CardImageView(card, size: .large).shadow(radius: 8, y: 4)
            } details: {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text.name(of: card).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text(verbatim: "\(card.setLabelWithLanguage) · \(card.displayNumber)").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Label("This isn't the card you're holding. It's in another language, so the number and price can be different.",
                          systemImage: "info.circle")
                        .font(.callout)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
        .presentationSizing(.page)
    }
}
