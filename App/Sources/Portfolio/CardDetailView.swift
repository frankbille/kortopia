import KortopiaKit
import SwiftUI

/// A card with all our copies of it, whatever their version.
struct CardDetailView: View {
    private let portfolio: Portfolio
    /// To open the set of the card. Nil: the card was opened from its set, which is right behind it.
    private let cardList: CardList?
    @State private var copies: CardCopies
    @State private var openSet: SetModel?
    /// The copies that the user is asked about, as they were when it was asked.
    @State private var removing: [CopyLine] = []
    @State private var confirmRemove = false
    @State private var conditionHelp = false
    /// The explanation of the calculated price, with text too large for a popover.
    @State private var priceHelp = false
    /// The line whose grading is chosen, as it was when it was tapped. Here: the row can go away under the sheet.
    @State private var grading: CopyLine?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText

    /// - Parameter version: the one that was tapped, whose lines come first.
    init(portfolio: Portfolio, card: SavedCard, version: String? = nil, cardList: CardList? = nil) {
        (self.portfolio, self.cardList) = (portfolio, cardList)
        _copies = State(initialValue: CardCopies(portfolio: portfolio, card: card, opened: version))
    }

    private var card: SavedCard { copies.card }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                if geometry.size.width > 600 {
                    HStack(spacing: 0) {
                        picture.padding(20).frame(width: geometry.size.width * 0.45)
                        list(pictureHeight: nil)
                    }
                } else {
                    // Lower on a small phone, so that our copies show under it.
                    list(pictureHeight: min(380, geometry.size.height * 0.45))
                }
            }
            .navigationTitle(Text.name(of: card))
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
            .navigationDestination(item: $openSet) { SetView(portfolio: portfolio, model: $0) }
        }
        .presentationSizing(.page)
        .saveFailedAlert(portfolio, active: openSet == nil)
        .sheet(isPresented: $conditionHelp) { ConditionHelp() }
        .sheet(isPresented: $priceHelp) { HelpSheet(text: PriceByConditionText.text) }
        .sheet(item: $grading) { GradingSheet(copies: copies, line: $0) }
        // Set here and not from the start, so that it is presented.
        .onAppear {
            portfolio.prices.load([card.id])
            if DebugLaunch.screen == "condition-help" { conditionHelp = true }
            if DebugLaunch.screen?.hasPrefix("grading") == true {
                grading = copies.lines.first { ($0.grading != nil) == (DebugLaunch.screen == "grading-edit") }
            }
        }
    }

    private func showSet() {
        guard let cardList else { return dismiss() }
        // Once, also with a double tap.
        guard openSet == nil else { return }
        openSet = SetModel(id: card.setKey, name: card.setName, portfolio: portfolio, list: cardList)
    }

    private var picture: some View {
        CardImageView(card, size: .large)
            .shadow(radius: 8, y: 4)
    }

    private func list(pictureHeight: CGFloat?) -> some View {
        let lines = copies.lines, names = copies.names, count = lines.reduce(0) { $0 + $1.count }
        return List {
            if let pictureHeight {
                picture
                    .frame(maxHeight: pictureHeight)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            CopiesSection(copies: copies, lines: lines, names: names, remove: ask, conditionHelp: { conditionHelp = true }, priceHelp: { priceHelp = true },
                          grade: { grading = $0 })
            Section {
                LabeledContent("Language", value: LanguageName.name(card.language))
                Button(action: showSet) {
                    LabeledContent("Set") {
                        HStack(spacing: 6) {
                            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing) {
                                Text.name(card.setName, in: card.language)
                                if !card.isEnglish { Text(verbatim: card.setID).font(.footnote) }
                            }
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .tint(.primary)
                .accessibilityHint(Text("Shows the set"))
                LabeledContent("Number", value: card.number)
            }
            prices(owned: Set(lines.map(\.version)), names)
            // One copy is removed on its line.
            if count > 1 {
                Section {
                    Button("Remove from portfolio", systemImage: "trash", role: .destructive) { ask(lines) }
                        .foregroundStyle(.red)
                }
            }
        }
        .animation(reduceMotion ? nil : .default, value: lines)
        .alert(question, isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                // Nothing is left of the card: back to where it was opened.
                if copies.remove(removing), copies.lines.isEmpty { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(removing.reduce(0) { $0 + $1.count }) cards are removed from your portfolio.")
        }
    }

    private func ask(_ lines: [CopyLine]) {
        removing = lines
        confirmRemove = true
    }

    /// By what tells the copies from the others, when there are any.
    private var question: Text {
        // A slab is always told apart, also when it is all there is.
        let alone = copies.lines.count <= 1
        guard removing.count == 1, let line = removing.first, !alone || line.grading != nil else { return Text("Remove \(card.name)?") }
        let what = [alone ? card.name : copies.names[line.version] ?? line.version, line.condition.isEmpty ? "" : CardCondition.name(line.condition),
                    line.grading.map(portfolio.gradings.name) ?? "", line.grading?.number ?? ""].filter { !$0.isEmpty }
        return Text("Remove \(what.isEmpty ? card.name : what.joined(separator: ", "))?")
    }

    private func prices(owned: Set<String>, _ names: [String: String]) -> some View {
        let prices = portfolio.prices[card.id]
        return Section {
            ForEach(prices?.prices ?? [], id: \.version) { price in
                LabeledContent {
                    VStack(alignment: .trailing) {
                        Text(verbatim: priceText.amount(price) ?? PriceText.none).foregroundStyle(.primary).monospacedDigit()
                        Text(verbatim: "Cardmarket").font(.caption)
                    }
                } label: {
                    Text(verbatim: names[price.version] ?? price.version)
                        .fontWeight(owned.contains(price.version) ? .semibold : .regular)
                }
            }
            if prices == nil { Text("Price not fetched yet") } else if prices?.prices.isEmpty == true { Text("No price") }
        } header: {
            Text("Price per card")
        } footer: {
            if let day = PriceText.day(prices?.day) { Text("Prices from \(PriceText.day(day))") }
        }
    }
}
