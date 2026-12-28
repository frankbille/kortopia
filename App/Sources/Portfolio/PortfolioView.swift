import KortopiaKit
import SwiftUI

struct PortfolioView: View {
    let portfolio: Portfolio
    let scan: () -> Void

    @AppStorage("portfolioSort") private var order = Portfolio.Order(.newest)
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
        let groups = portfolio.groups(order, matching: search)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PortfolioSummary(portfolio: portfolio)
                // Wider cards with the largest text sizes, so that names and prices have room.
                let width: (min: CGFloat, max: CGFloat) = typeSize.isAccessibilitySize ? (260, 340) : (150, 220)
                let columns = [GridItem(.adaptive(minimum: width.min, maximum: width.max), spacing: 14, alignment: .top)]
                LazyVGrid(columns: columns, spacing: 20, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                Button { open = entry } label: { CardCell(portfolio: portfolio, entry: entry) }
                                    .buttonStyle(.plain)
                            }
                        } header: {
                            if let name = group.setName { SetHeader(name: name, shown: group.shown, total: group.total) }
                        }
                    }
                }
                // A new grid with and without headers: one that got them later stopped pinning them when the sets were turned around.
                .id(order.sort == .set)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .overlay {
            if groups.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .searchable(text: $search, prompt: Text("Name, number or set"))
        .refreshable { await portfolio.refreshPrices(olderThan: PriceBook.pullAge) }
        .toolbar { sortMenu }
    }

    private var sortMenu: some View {
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker("Sort", selection: $order.sort) {
                ForEach(Portfolio.Sort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Order", selection: $order.reversed) {
                ForEach([false, true], id: \.self) { Text(order.sort.direction(reversed: $0)).tag($0) }
            }
            .pickerStyle(.inline)
        }
        .accessibilityValue(Text(verbatim: [order.sort.title, order.sort.direction(reversed: order.reversed)]
            .map { String(localized: $0) }.joined(separator: ", ")))
    }
}

private extension Portfolio.Sort {
    var title: LocalizedStringResource {
        switch self {
        case .newest: "Date added"
        case .name: "Name"
        case .value: "Value"
        case .set: "Set"
        }
    }

    func direction(reversed: Bool) -> LocalizedStringResource {
        switch self {
        case .newest: reversed ? "Oldest first" : "Newest first"
        case .name, .set: reversed ? "Z to A" : "A to Z"
        case .value: reversed ? "Lowest first" : "Highest first"
        }
    }
}

private struct PortfolioSummary: View {
    let portfolio: Portfolio

    var body: some View {
        let totals = portfolio.totals
        VStack(alignment: .leading, spacing: 2) {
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
