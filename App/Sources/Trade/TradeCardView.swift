import KortopiaKit
import SwiftUI

/// A card of the comparison, large, to set its version and condition.
struct TradeCardView: View {
    let trade: Trade
    let portfolio: Portfolio
    let id: UUID
    /// As when it was opened, so that no chip moves.
    @State private var prices: CardPrices?
    @State private var help = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.priceText) private var priceText
    @Environment(\.gradings) private var gradings

    init(trade: Trade, portfolio: Portfolio, id: UUID) {
        (self.trade, self.portfolio, self.id) = (trade, portfolio, id)
        _prices = State(initialValue: trade.row(id).flatMap { portfolio.prices[$0.card.card.id] })
    }

    var body: some View {
        if let row = trade.row(id) {
            CardPreview(portfolio: portfolio, card: row.card.card,
                        version: Binding(get: { row.card.version }, set: { trade.setVersion($0, of: id) }), prices: .some(prices)) {
                // The card and its versions need the room.
                footer(row).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .sheet(isPresented: $help) { ConditionHelp() }
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    private func footer(_ row: Trade.Comparison.Row) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                ConditionMenu(title: Text("Condition"), condition: row.card.condition, grading: row.card.grading, graded: trade.gradings(for: id),
                              chooseGrading: { trade.setGrading($0, of: id) }, help: { help = true }) { trade.setCondition($0, of: id) }
                    .frame(minHeight: 44)
                Divider()
                LabeledContent("Price") {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: CardCell.value(row.worth, known: row.known, priceText)).monospacedDigit()
                            .foregroundStyle(row.worth == nil ? .secondary : .primary)
                            .fontWeight(row.worth == nil ? .regular : .bold)
                        if row.worth?.asUngraded == true { AsUngraded() }
                    }
                }
                .frame(minHeight: 44)
                // One element: the label is otherwise also read by itself.
                .accessibilityRepresentation {
                    Text(verbatim: "\(String(localized: "Price")), \(CardCell.spoken(row.worth, known: row.known, priceText))"
                         + (row.worth?.asUngraded == true ? ", " + String(localized: "as ungraded") : ""))
                }
                if let sources = row.worth?.sources, !PriceCredit.of(sources).isEmpty {
                    PriceCredits(sources: sources).frame(maxWidth: .infinity, alignment: .trailing).padding(.top, -8).padding(.bottom, 12)
                }
            }
            .padding(.horizontal, 16)
            .background(Color(.secondarySystemFill), in: .rect(cornerRadius: 14))
            // The picture needs the height, so remove is only its trash can when the words don't fit on one line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    moveButton(row)
                    removeButton.fixedSize()
                }
                // Else the words of the move button shrink.
                HStack(spacing: 10) {
                    moveButton(row)
                    removeButton.labelStyle(.iconOnly).fixedSize()
                }
            }
        }
    }

    private func moveButton(_ row: Trade.Comparison.Row) -> some View {
        Button {
            if trade.move(id) { trade.opened = nil }
        } label: {
            Label("Move to the other side", systemImage: row.card.side.arrow)
                .font(.headline).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    private var removeButton: some View {
        Button(role: .destructive) {
            trade.remove(id)
        } label: {
            Label("Remove", systemImage: "trash").font(.headline).frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.red)
    }
}
