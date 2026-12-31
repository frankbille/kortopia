import CardScanner
import KortopiaKit
import SwiftUI

/// The found card, or one of the offered ones, large, to compare with the card in the hand. An offered one is only chosen by adding
/// it here.
struct ScanPreview: View {
    let model: ScanModel
    let card: Card
    @State private var version: String
    /// What the result had added when this was opened. It stays like that: adding closes the view, and it must not say that it is about
    /// one more while it closes.
    @State private var added: Set<String>
    @State private var numberOnly: Bool
    /// It was found, and isn't one of several to choose from. As above.
    @State private var found: Bool
    /// Chosen by hand: no scan is behind it, so "Wrong card" makes no sense.
    @State private var byHand: Bool
    /// It is one of several in more than one language.
    @State private var mixed: Bool

    init(model: ScanModel, card: Card) {
        (self.model, self.card) = (model, card)
        // Only a found card has a result while it is looked at.
        let result: ScanResult? = if case .found(let result) = model.state { result } else { nil }
        _version = State(initialValue: result?.version ?? card.versions.first ?? "")
        _added = State(initialValue: Set((result?.added ?? [:]).keys))
        _numberOnly = State(initialValue: result?.numberOnly ?? false)
        _found = State(initialValue: result != nil)
        _byHand = State(initialValue: result?.byHand ?? false)
        let offered: [Card] = if case .choose(let cards) = model.state { cards } else { [] }
        _mixed = State(initialValue: CardLabel.mixed(offered))
    }

    var body: some View {
        CardPreview(portfolio: model.portfolio, card: SavedCard(card), version: $version, added: added, namesLanguage: mixed) {
            VStack(spacing: 10) {
                if numberOnly {
                    Label("Check the number: this card has no picture to compare", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                addButton
            }
            .toolbar {
                if found && !byHand { ToolbarItem(placement: .cancellationAction) { Button("Wrong card") { model.reject() } } }
            }
        }
        .onChange(of: version) { model.select(version: version) }
    }

    /// A comparison goes on without a portfolio.
    private var available: Bool { model.trade.isOn || model.portfolio.available }

    private var addButton: some View {
        Button { model.addPreviewed(version: version) } label: {
            AddLabel(added: 0, more: added.contains(version), available: available)
        }
        .buttonStyle(AddButtonStyle())
        .disabled(!available)
    }
}
