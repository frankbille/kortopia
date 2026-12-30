import KortopiaKit
import SwiftUI

struct CardDetailView: View {
    let portfolio: Portfolio
    let id: PortfolioEntry.ID
    /// To open the set of the card. Nil: the card was opened from its set, which is right behind it.
    var cardList: CardList?
    @State private var openSet: SetModel?
    @State private var confirmRemove = false
    @State private var showConditions = false
    @State private var conditionHelp = false
    /// The explanation of the calculated price, with text too large for a popover.
    @State private var priceHelp = false
    /// Fewer copies were asked for and they differ: which one goes?
    @State private var askWhich = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText

    var body: some View {
        NavigationStack {
            // Not a `Group`: without the card it would be nothing, and take the open set along.
            ZStack {
                if let entry = portfolio.current(id) {
                    GeometryReader { geometry in
                        if geometry.size.width > 600 {
                            HStack(spacing: 0) {
                                picture(entry).padding(20).frame(width: geometry.size.width * 0.45)
                                list(entry, withPicture: false)
                            }
                        } else {
                            list(entry, withPicture: true)
                        }
                    }
                    .navigationTitle(Text.name(of: entry.card))
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
            .navigationDestination(isPresented: $showConditions) { ConditionsView(portfolio: portfolio, id: id) }
            .navigationDestination(item: $openSet) { set in
                // The card can be removed from its set. Then there is none to go back to, only the screen it was opened from.
                let removed = portfolio.current(id) == nil
                SetView(portfolio: portfolio, model: set)
                    .navigationBarBackButtonHidden(removed)
                    .toolbar {
                        if removed {
                            ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                        }
                    }
            }
        }
        .presentationSizing(.page)
        .saveFailedAlert(portfolio, active: openSet == nil)
        .sheet(isPresented: $conditionHelp) { ConditionHelp() }
        .sheet(isPresented: $priceHelp) { PriceByConditionHelpSheet() }
        .onAppear {
            // Set here and not from the start, so that the push happens.
            if DebugLaunch.screen == "conditions" { showConditions = true }
            if DebugLaunch.screen == "condition-help" { conditionHelp = true }
        }
    }

    private func showSet(of card: SavedCard) {
        guard let cardList else { return dismiss() }
        // Once, also with a double tap.
        guard openSet == nil else { return }
        openSet = SetModel(id: card.setKey, name: card.setName, portfolio: portfolio, list: cardList)
    }

    private func picture(_ entry: PortfolioEntry) -> some View {
        CardImageView(entry.card, size: .large)
            .shadow(radius: 8, y: 4)
    }

    private func list(_ entry: PortfolioEntry, withPicture: Bool) -> some View {
        let prices = portfolio.prices[entry.card.id]
        let versions = unique(entry.card.versions + [entry.version] + (prices?.prices.map(\.version) ?? []))
        let names = VersionName.names(versions)
        return List {
            if withPicture {
                picture(entry)
                    .frame(maxHeight: 380)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                LabeledContent("Language", value: LanguageName.name(entry.card.language))
                Button { showSet(of: entry.card) } label: {
                    LabeledContent("Set") {
                        HStack(spacing: 6) {
                            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing) {
                                Text.name(entry.card.setName, in: entry.card.language)
                                if !entry.card.isEnglish { Text(verbatim: entry.card.setID).font(.footnote) }
                            }
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .tint(.primary)
                .accessibilityHint(Text("Shows the set"))
                LabeledContent("Number", value: entry.card.number)
                Stepper(value: quantity(entry), in: 1...max(999, entry.quantity)) {
                    LabeledContent("Quantity", value: entry.quantity.formatted())
                }
                .confirmationDialog("Which card do you want to remove?", isPresented: $askWhich, titleVisibility: .visible) {
                    ForEach(CardCondition.counts(entry.copies), id: \.code) { each in
                        Button {
                            portfolio.removeOne(of: entry, condition: each.code)
                        } label: {
                            Text(verbatim: CardCondition.name(each.code) + (each.count > 1 ? " · ×\(each.count)" : ""))
                        }
                    }
                }
                let choices = unique(entry.card.versions + [entry.version]).filter { !$0.isEmpty || entry.version.isEmpty }
                if choices.count > 1 {
                    Picker("Version", selection: version(entry)) {
                        ForEach(choices, id: \.self) { Text(verbatim: names[$0] ?? $0).tag($0) }
                    }
                }
                condition(entry)
            }
            PriceByCondition(portfolio: portfolio, entry: entry) { priceHelp = true }
            Section {
                ForEach(prices?.prices ?? [], id: \.version) { price in
                    LabeledContent {
                        VStack(alignment: .trailing) {
                            Text(verbatim: priceText.amount(price) ?? PriceText.none).foregroundStyle(.primary).monospacedDigit()
                            Text(verbatim: "Cardmarket").font(.caption)
                        }
                    } label: {
                        Text(verbatim: names[price.version] ?? price.version)
                            .fontWeight(price.version == entry.version ? .semibold : .regular)
                    }
                }
                if prices == nil { Text("Price not fetched yet") } else if prices?.prices.isEmpty == true { Text("No price") }
            } header: {
                Text("Price per card")
            } footer: {
                if let day = PriceText.day(prices?.day) { Text("Prices from \(PriceText.day(day))") }
            }
            Section {
                Button("Remove from portfolio", systemImage: "trash", role: .destructive) { confirmRemove = true }
                    .foregroundStyle(.red)
            }
        }
        .alert("Remove \(entry.card.name)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                if portfolio.remove(entry) { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(entry.quantity) cards are removed from your portfolio.")
        }
    }

    /// One copy is set right here, several have a screen of their own.
    @ViewBuilder private func condition(_ entry: PortfolioEntry) -> some View {
        if entry.quantity == 1 {
            ConditionMenu(title: Text("Condition"), condition: entry.copies[0].condition, help: { conditionHelp = true }) {
                portfolio.setCondition($0, of: entry.copies, in: entry)
            }
        } else {
            Button { showConditions = true } label: {
                LabeledContent("Condition") {
                    HStack(spacing: 6) {
                        // With large text it is under the title.
                        Text(verbatim: CardCondition.summary(entry.copies)).multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .tint(.primary)
        }
    }

    private func unique(_ versions: [String]) -> [String] {
        versions.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func quantity(_ entry: PortfolioEntry) -> Binding<Int> {
        Binding(get: { entry.quantity }, set: { new in
            if new < entry.quantity, Set(entry.copies.map(\.condition)).count > 1 { askWhich = true } else { portfolio.setQuantity(new, of: entry) }
        })
    }

    private func version(_ entry: PortfolioEntry) -> Binding<String> {
        Binding(get: { entry.version }, set: { new in
            _ = portfolio.changeVersion(of: entry, to: new)
        })
    }
}
