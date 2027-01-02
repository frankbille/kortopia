import KortopiaKit
import SwiftUI

/// One set: the cards we have of it, or all its cards.
struct SetView: View {
    let portfolio: Portfolio
    let model: SetModel

    @Environment(SyncModel.self) private var sync
    @AppStorage("setScope") private var scope = SetModel.Scope.all
    @AppStorage("setOrder") private var order = SetModel.Order(.number)
    @AppStorage("setCount") private var count = SetModel.Count.cards
    /// What is counted, with text too large for a popover.
    @State private var masterHelp = false
    @State private var open: SetModel.Item?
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
        let master = count == .master ? model.master : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                top(master)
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
                        ForEach(items) { cell($0, among: shown, of: master) }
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
        .toolbar {
            SortMenu(order: $order, chosen: count == .master ? count.title : nil) {
                Picker("Count", selection: $count) {
                    ForEach(SetModel.Count.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            }
        }
        .onChange(of: scope) { model.settle() }
        .onChange(of: order) { model.settle() }
        .onChange(of: model.listed, initial: true) {
            model.settle()
            if DebugLaunch.screen == "set-card", missing == nil, open == nil {
                let id = DebugScreens.id(DebugLaunch.card ?? "sv03.5-151")
                if let item = model.items(.all, order).first(where: { $0.id == id }) { if item.owned { open = item } else { missing = item } }
            }
        }
        .onChange(of: returns) { (open, missing, masterHelp) = (nil, nil, false) }
        .sheet(item: $open) { CardDetailView(portfolio: portfolio, card: $0.card, masterOf: master == nil ? nil : model) }
        .sheet(item: $missing) { MissingCardPreview(portfolio: portfolio, card: $0.card, progress: master?.progress(of: $0.id, versions: [])) }
        .sheet(isPresented: $masterHelp) { HelpSheet(text: Self.masterHelp) }
        .saveFailedAlert(portfolio, active: open == nil && missing == nil)
    }

    // MARK: The top

    private static var masterHelp: String {
        String(localized: "Each card counts once, also those above the set's printed number. Its reverse counts as one more, and so does each pattern, such as Poké Ball. A first edition is the same as the ordinary card.\n\nStamped cards and other special versions are shown, but they don't count. Several copies of a version count once.")
    }

    private func top(_ master: MasterSet?) -> some View {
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
                if let master {
                    let owned = model.owned(of: master)
                    HStack(spacing: 0) {
                        Text("\(owned) of \(master.total) versions")
                        HelpButton(label: "What is counted", text: Self.masterHelp) { masterHelp = true }
                    }
                    ProgressView(value: Double(owned), total: Double(max(master.total, 1))).accessibilityHidden(true)
                } else if let total = model.total {
                    Text("\(owned) of \(total) different cards")
                    ProgressView(value: Double(owned), total: Double(max(total, 1))).accessibilityHidden(true)
                } else {
                    Text("\(owned) different cards")
                }
                if count == .master, master == nil, !model.loading {
                    Text("Master set not counted: the card list lacks versions.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if owned > 0 {
                ValueSummary(totals: totals, font: .title2.bold(),
                             counted: totals.cards == owned ? Text("\(totals.cards) cards")
                                 : Text("\(totals.cards) cards, counting every copy"))
                PriceCredits(sources: totals.sources).padding(.top, -8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The cards

    private func cell(_ item: SetModel.Item, among shown: SetModel.Scope, of master: MasterSet?) -> some View {
        Button { if item.owned { open = item } else { missing = item } } label: { card(item, among: shown, of: master) }
            .buttonStyle(.plain)
    }

    private func card(_ item: SetModel.Item, among shown: SetModel.Scope, of master: MasterSet?) -> CardCell {
        // A card that we don't have is missing, whatever is counted.
        let progress = item.owned ? master?.progress(of: item.id, versions: item.entries.map(\.version)) : nil
        let part = progress.flatMap { $0.complete || $0.total == 0 ? nil : String(localized: "\($0.owned) of \($0.total)") }
        let notes = progress.flatMap { $0.complete ? nil : [MasterText.uncounted($0, of: item.card), MasterText.missing($0)].compactMap(\.self) } ?? []
        let versions = item.entries.count > 1 ? CopyText.versions(item.entries) : nil
        let detail = item.entries.count == 1 ? CardCell.detail(item.card, version: item.entries[0].version) : item.card.number
        let worth = model.worth(item), known = model.isPriceKnown(item)
        // With several versions there is no one condition to show.
        let copies = item.entries.count == 1 ? item.entries[0].copies : []
        let all = item.entries.flatMap(\.copies)
        return CardCell(card: item.card, detail: detail, versions: versions, value: CardCell.value(worth, known: known, priceText), quantity: item.quantity,
                        part: part, notes: notes, checked: progress.map(\.complete) ?? (shown == .all && item.owned), dimmed: shown == .all && !item.owned, condition: CardCondition.shortSummary(copies),
                        graded: portfolio.gradings.badge(all), asUngraded: worth?.asUngraded == true,
                        spoken: CardLabel.list(item.card.spokenName, [detail, CardCell.spoken(worth, known: known, priceText)]),
                        state: item.owned ? CardCell.state(([String(localized: "You have \(item.quantity)"), versions, progress.flatMap(MasterText.spoken)].compactMap(\.self) + notes).joined(separator: ", "),
                                                          all.contains { $0.grading != nil } ? all : copies, portfolio.gradings, asUngraded: worth?.asUngraded == true)
                            : Text("Missing"))
    }
}

/// A card that we don't have, large, with its price. It can't be added here.
private struct MissingCardPreview: View {
    let portfolio: Portfolio
    let card: SavedCard
    /// Where all versions count.
    let progress: MasterSet.Progress?
    @State private var version: String

    init(portfolio: Portfolio, card: SavedCard, progress: MasterSet.Progress?) {
        (self.portfolio, self.card, self.progress) = (portfolio, card, progress)
        _version = State(initialValue: card.versions.first ?? "")
    }

    var body: some View {
        CardPreview(portfolio: portfolio, card: card, version: $version) {
            if let missing = progress.flatMap({ MasterText.missing($0, all: true) }) {
                Text(verbatim: missing).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
            .onAppear { portfolio.prices.load([card.id]) }
    }
}

extension SetModel.Count {
    var title: LocalizedStringResource {
        switch self {
        case .cards: "Different cards"
        case .master: "Master set"
        }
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
