import CardScanner
import KortopiaKit
import SwiftUI

/// One of the offered cards, large, to compare with the card in the hand. Only adding it here chooses it.
struct ChoicePreview: View {
    let model: ScanModel
    let card: Card
    @State private var version: String

    init(model: ScanModel, card: Card) {
        (self.model, self.card) = (model, card)
        _version = State(initialValue: card.versions.first ?? "")
    }

    var body: some View {
        CardPreview(portfolio: model.portfolio, card: SavedCard(card), version: $version) { addButton }
    }

    private var addButton: some View {
        Button { model.addPreviewed(version: version) } label: {
            AddLabel(added: 0, available: model.portfolio.available)
        }
        .buttonStyle(AddButtonStyle())
        .disabled(!model.portfolio.available)
    }
}
