import KortopiaKit
import SwiftUI

struct CardDetailView: View {
    let portfolio: Portfolio
    /// Changes when another version turns out to have an entry already.
    @State var id: UUID
    @State private var confirmRemove = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let entry = portfolio.entry(id) {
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
                    .navigationTitle(entry.card.name)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
        .presentationSizing(.page)
        .saveFailedAlert(portfolio)
    }

    private func picture(_ entry: PortfolioEntry) -> some View {
        CardImageView(entry.card, size: .high)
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
                LabeledContent("Set", value: entry.card.setName)
                LabeledContent("Number", value: entry.card.number)
                Stepper(value: quantity(entry), in: 1...999) {
                    LabeledContent("Quantity", value: entry.quantity.formatted())
                }
                let choices = unique(entry.card.versions + [entry.version]).filter { !$0.isEmpty || entry.version.isEmpty }
                if choices.count > 1 {
                    Picker("Version", selection: version(entry)) {
                        ForEach(choices, id: \.self) { Text(verbatim: names[$0] ?? $0).tag($0) }
                    }
                }
            }
            Section {
                ForEach(prices?.prices ?? [], id: \.version) { price in
                    LabeledContent {
                        VStack(alignment: .trailing) {
                            Text(verbatim: PriceText.amount(price) ?? PriceText.none).foregroundStyle(.primary).monospacedDigit()
                            Text(verbatim: price.eur ?? price.eurLow != nil ? "Cardmarket" : "TCGplayer").font(.caption)
                            if let both = PriceText.uncertain(price) {
                                Text("Uncertain: \(both.tcgplayer) at TCGplayer").font(.caption).foregroundStyle(.orange)
                            }
                        }
                    } label: {
                        Text(verbatim: names[price.version] ?? price.version)
                            .fontWeight(price.version == entry.version ? .semibold : .regular)
                    }
                }
                if prices?.prices.isEmpty ?? true { Text("No price") }
            } header: {
                Text("Price per card")
            } footer: {
                if let fetched = prices?.fetchedAt { Text("Fetched \(fetched.formatted(.relative(presentation: .named)))") }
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

    private func unique(_ versions: [String]) -> [String] {
        versions.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func quantity(_ entry: PortfolioEntry) -> Binding<Int> {
        Binding(get: { entry.quantity }, set: { portfolio.setQuantity($0, of: entry) })
    }

    private func version(_ entry: PortfolioEntry) -> Binding<String> {
        Binding(get: { entry.version }, set: { new in
            if let now = portfolio.changeVersion(of: entry, to: new) { id = now.id }
        })
    }
}
