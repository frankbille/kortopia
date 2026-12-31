import KortopiaKit
import SwiftUI

/// After "Wrong card": which card it really was. Leaving it out is one tap, and so is taking "Wrong card" back.
struct RightCardView: View {
    let model: ScanModel
    let rejected: Rejection
    @State private var search: CardSearch
    @State private var text = ""
    @State private var typing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: ScanModel, rejected: Rejection) {
        (self.model, self.rejected) = (model, rejected)
        _search = State(initialValue: CardSearch(catalog: model.portfolio.catalog, language: rejected.card.language))
        // The keyboard would cover the cards that it may well be.
        _typing = State(initialValue: rejected.alike.isEmpty)
    }

    private var blank: Bool { text.allSatisfy(\.isWhitespace) }

    var body: some View {
        NavigationStack {
            List {
                if !blank {
                    ForEach(search.cards, id: \.id, content: row)
                } else if !rejected.alike.isEmpty {
                    Section("Similar cards") { ForEach(rejected.alike, id: \.id, content: row) }
                }
            }
            // More of the cards above the keyboard.
            .listStyle(.plain)
            .overlay {
                if !blank, search.cards.isEmpty {
                    if search.loading { ProgressView() } else if search.searched == text { ContentUnavailableView.search(text: text) }
                }
            }
            .searchable(text: $text, isPresented: $typing, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Name, number or set"))
            // Skip stays where it is while somebody types.
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .autocorrectionDisabled()
            .navigationTitle("Which card was it?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.keepRejected() } }
                ToolbarItem(placement: .confirmationAction) { Button("Skip") { model.skipRejected() } }
            }
        }
        .task(id: text) { await search.search(text) }
        .saveFailedAlert(model.portfolio)
    }

    private func row(_ card: SavedCard) -> some View {
        // With very large text the picture is above, to leave the text the whole width.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return Button { model.correct(card) } label: {
            layout {
                CardImageView(card).frame(width: 46, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text.name(of: card).font(.headline)
                    Text(verbatim: "\(card.setLabel) · \(card.number)").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // As the sheet, which is lighter on an iPad.
        .listRowBackground(Color.clear)
        .accessibilityLabel(Text(CardLabel.list(card.spokenName, [card.setLabel, card.number])))
    }
}
