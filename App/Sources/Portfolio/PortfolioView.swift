import KortopiaKit
import SwiftUI

struct PortfolioView: View {
    let portfolio: Portfolio
    let scan: () -> Void

    @AppStorage("portfolioSort") private var sort = Portfolio.Sort.newest
    @State private var search = ""
    @State private var open: PortfolioEntry?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Portfolio")
        }
        .onAppear {
            portfolio.prices.load(portfolio.entries.map(\.card.id))
            if DebugLaunch.screen == "card" {
                let id = "en/\(DebugLaunch.card ?? "sv08.5-074")"
                open = portfolio.entries.first { $0.card.id == id }
            }
        }
        .task { await portfolio.refreshPrices() }
        .sheet(item: $open) { CardDetailView(portfolio: portfolio, id: $0.id) }
        .saveFailedAlert(portfolio, active: open == nil)
    }

    @ViewBuilder private var content: some View {
        if let problem = portfolio.problem {
            ContentUnavailableView("Your portfolio can't be opened", systemImage: "exclamationmark.triangle",
                                   description: Text("\(reason(problem)) Nothing was deleted."))
        } else if portfolio.entries.isEmpty {
            ContentUnavailableView {
                Label("No cards yet", systemImage: "square.stack")
            } description: {
                Text("The cards you add show up here.")
            } actions: {
                Button("Scan a card", systemImage: "viewfinder", action: scan)
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color(.systemBackground))
                    .controlSize(.large)
            }
        } else {
            grid
        }
    }

    private func reason(_ problem: Portfolio.Problem) -> String {
        switch problem {
        case .newerVersion: String(localized: "It was saved by a newer version of Kortopia. Update the app.")
        case .damaged: String(localized: "The file is damaged.")
        case .unreadable: String(localized: "The file can't be read right now.")
        }
    }

    private var grid: some View {
        let entries = portfolio.list(sortedBy: sort, matching: search)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summary
                // Wider cards with the largest text sizes, so that names and prices have room.
                let width: (min: CGFloat, max: CGFloat) = typeSize.isAccessibilitySize ? (260, 340) : (150, 220)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: width.min, maximum: width.max), spacing: 14, alignment: .top)], spacing: 20) {
                    ForEach(entries) { entry in
                        Button { open = entry } label: { CardCell(portfolio: portfolio, entry: entry) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .overlay {
            if entries.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .searchable(text: $search, prompt: Text("Name, number or set"))
        .refreshable { await portfolio.refreshPrices(olderThan: PriceBook.pullAge) }
        .toolbar {
            Menu("Sort", systemImage: "arrow.up.arrow.down") {
                Picker("Sort", selection: $sort) {
                    Text("Newest").tag(Portfolio.Sort.newest)
                    Text("Name").tag(Portfolio.Sort.name)
                    Text("Value").tag(Portfolio.Sort.value)
                    Text("Set").tag(Portfolio.Sort.set)
                }
            }
        }
    }

    private var summary: some View {
        let totals = portfolio.totals
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: PriceText.euro(totals.value)).font(.largeTitle.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
            HStack(spacing: 4) {
                Text("\(totals.cards) cards")
                if totals.unpriced > 0 {
                    Text(verbatim: "·")
                    Text("\(totals.unpriced) without a price")
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
