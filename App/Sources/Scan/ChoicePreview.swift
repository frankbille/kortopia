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
    }
}
