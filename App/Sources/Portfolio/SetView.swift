import KortopiaKit
import SwiftUI

/// One set: the cards we have of it, or all its cards.
struct SetView: View {
    let portfolio: Portfolio
    let model: SetModel

    @Environment(SyncModel.self) private var sync
    @AppStorage("setScope") private var scope = SetModel.Scope.all
    @AppStorage("setOrder") private var order = SetModel.Order(.number)
    @State private var open: PortfolioEntry?
    @State private var missing: SetModel.Item?
    @State private var titleHeight: CGFloat = 0
    /// The name at the top has scrolled away, so the bar shows it.
    @State private var scrolledPast = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.returns) private var returns
    @Environment(\.priceText) private var priceText

    var body: some View {
        // Without the set in the card list there is nothing but our own cards to show.
        let choice = model.listed || model.loading
        let shown = choice ? scope : .owned
        let items = model.items(shown, order)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                top
                if choice {
                    Picker("Cards", selection: $scope) {
                        Text("My cards").tag(SetModel.Scope.owned)
                        Text("All cards").tag(SetModel.Scope.all)
                    }
                    .pickerStyle(.segmented)
                }
                if items.isEmpty && shown == .owned {
                    ContentUnavailableView("You have no cards from this set", systemImage: "square.stack")
                } else {
                    LazyVGrid(columns: CardCell.columns(typeSize), spacing: 20) {
                        ForEach(items) { cell($0, among: shown) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .refreshable {
            await sync.sync()
            model.settle()
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > titleHeight } action: { scrolledPast = $1 }
        // Only one of the two names at a time, for VoiceOver too.
        .navigationTitle(scrolledPast ? Text.name(model.name, in: model.language) : Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SortMenu(order: $order) }
        .onChange(of: scope) { model.settle() }
        .onChange(of: order) { model.settle() }
        .onChange(of: model.listed, initial: true) {
            model.settle()
            if DebugLaunch.screen == "set-card", missing == nil {
                let id = DebugScreens.id(DebugLaunch.card ?? "sv03.5-151")
                missing = model.items(.all, order).first { $0.id == id && !$0.owned }
            }
        }
        .onChange(of: returns) { (open, missing) = (nil, nil) }
        .sheet(item: $open) { CardDetailView(portfolio: portfolio, id: $0.id) }
        .sheet(item: $missing) { MissingCardPreview(portfolio: portfolio, card: $0.card) }
        .saveFailedAlert(portfolio, active: open == nil && missing == nil)
    }

    // MARK: The top

    private var top: some View {
        let owned = model.ownedCount, totals = model.totals
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text.name(model.name, in: model.language).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleHeight = $0 }
                if let label = CardLabel.set(model.id) {
                    Text(verbatim: label).font(.subheadline).foregroundStyle(.secondary)
                }
                if let released = model.released {
                    Text("Released \(PriceText.day(released))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if let total = model.total {
                    Text("\(owned) of \(total) different cards")
                    ProgressView(value: Double(owned), total: Double(max(total, 1))).accessibilityHidden(true)
                } else {
                    Text("\(owned) different cards")
                }
            }
            if owned > 0 {
                ValueSummary(totals: totals, font: .title2.bold(),
                             counted: totals.cards == owned ? Text("\(totals.cards) cards")
                                 : Text("\(totals.cards) cards, counting every copy"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The cards

    @ViewBuilder private func cell(_ item: SetModel.Item, among shown: SetModel.Scope) -> some View {
        if !item.owned {
            Button { missing = item } label: { card(item, among: shown) }
                .buttonStyle(.plain)
        } else if item.entries.count == 1 {
            Button { open = item.entries[0] } label: { card(item, among: shown) }
                .buttonStyle(.plain)
        } else {
            VersionsButton(portfolio: portfolio, item: item, open: $open) { card(item, among: shown) }
        }
    }

    private func card(_ item: SetModel.Item, among shown: SetModel.Scope) -> CardCell {
        var detail = item.card.number
        if item.entries.count > 1 {
            detail += " · " + String(localized: "\(item.entries.count) versions")
        } else if let entry = item.entries.first {
            detail = CardCell.detail(item.card, version: entry.version)
        }
        let worth = model.worth(item), known = model.isPriceKnown(item)
        // With several versions there is no one condition to show.
        let copies = item.entries.count == 1 ? item.entries[0].copies : []
        return CardCell(card: item.card, detail: detail, value: CardCell.value(worth, known: known, priceText), quantity: item.quantity,
                        checked: shown == .all && item.owned, dimmed: shown == .all && !item.owned, condition: CardCondition.shortSummary(copies),
                        spoken: CardLabel.list(item.card.spokenName, [detail, CardCell.spoken(worth, known: known, priceText)]),
                        state: item.owned ? CardCell.state(String(localized: "You have \(item.quantity)"), copies) : Text("Missing"))
    }
}

/// A card that we have several versions of: a tap asks which one to open. Not a `Menu`, which hides the card while it is open.
private struct VersionsButton<Label: View>: View {
    let portfolio: Portfolio
    let item: SetModel.Item
    @Binding var open: PortfolioEntry?
    @ViewBuilder let label: Label
    @State private var asking = false
    @Environment(\.returns) private var returns
    @Environment(\.priceText) private var priceText

    var body: some View {
        Button { asking = true } label: { label }
            .buttonStyle(.plain)
            .confirmationDialog("Which version?", isPresented: $asking, titleVisibility: .visible) {
                let names = VersionName.names(item.card.versions)
                ForEach(item.entries) { entry in
                    let name = names[entry.version] ?? VersionName.name(entry.version)
                    let worth = portfolio.worth(of: entry), known = portfolio.prices[entry.card.id] != nil
                    let line = { (value: String) in [name, "×\(entry.quantity)", value].filter { !$0.isEmpty }.joined(separator: " · ") }
                    Button { open = entry } label: { Text(verbatim: line(CardCell.value(worth, known: known, priceText))) }
                        .accessibilityLabel(Text(verbatim: line(CardCell.spoken(worth, known: known, priceText))))
                }
            }
            .onChange(of: returns) { asking = false }
    }
}

/// A card that we don't have, large, with its price. It can't be added here.
private struct MissingCardPreview: View {
    let portfolio: Portfolio
    let card: SavedCard
    @State private var version: String

    init(portfolio: Portfolio, card: SavedCard) {
        (self.portfolio, self.card) = (portfolio, card)
        _version = State(initialValue: card.versions.first ?? "")
    }

    var body: some View {
        CardPreview(portfolio: portfolio, card: card, version: $version) {}
            .onAppear { portfolio.prices.load([card.id]) }
    }
}

extension SetModel.Sort: SortChoice {
    var title: LocalizedStringResource {
        switch self {
        case .number: "Number"
        case .name: "Name"
        case .value: "Value"
        }
    }

    func direction(reversed: Bool) -> LocalizedStringResource {
        switch self {
        case .number: reversed ? "Highest first" : "Lowest first"
        case .name: reversed ? "Z to A" : "A to Z"
        case .value: reversed ? "Lowest first" : "Highest first"
        }
    }
}
