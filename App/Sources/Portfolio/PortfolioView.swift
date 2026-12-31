import KortopiaKit
import SwiftUI

struct PortfolioView: View {
    let home: Home
    let signOut: () async -> Void
    let scan: () -> Void
    private var portfolio: Portfolio { home.portfolio }

    @AppStorage("portfolioSort") private var order = Portfolio.Order(.newest)
    @State private var search = ""
    /// Whether the question about scan results is there. Decided only when the portfolio appears, so that it never comes up under a finger.
    @State private var ask = false
    @State private var open: PortfolioEntry?
    @State private var openSet: SetModel?
    @State private var showSettings = ["settings", "currency"].contains(DebugLaunch.screen)
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText
    @Environment(\.returns) private var returns

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Portfolio")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Settings", systemImage: "gearshape") { showSettings = true }
                            .badge(home.sync.signedOut ? Text(verbatim: "!") : nil)
                            .accessibilityValue(home.sync.signedOut ? Text("Signed out") : Text(verbatim: ""))
                    }
                }
                // Here and not on the grid: the set stays when its last card was the last of the portfolio.
                .navigationDestination(item: $openSet) { SetView(portfolio: portfolio, model: $0) }
        }
        .onAppear {
            ask = mayAsk
            portfolio.prices.load(portfolio.entries.map(\.card.id))
            home.history.load()
            if let screen = DebugLaunch.screen, ["card", "condition-help", "grading", "grading-edit", "grading-help", "grading-code"].contains(screen) {
                let id = DebugScreens.id(DebugLaunch.card ?? "sv08.5-074")
                open = portfolio.entries.first { $0.card.id == id }
            }
            if let screen = DebugLaunch.screen, ["set", "set-card", "set-unknown"].contains(screen) {
                let id = DebugScreens.id(DebugLaunch.set ?? "sv03.5")
                openSet = setModel(id, name: portfolio.entries.first { $0.card.setKey == id }?.card.setName ?? id)
            }
        }
        .sheet(item: $open) { CardDetailView(portfolio: portfolio, card: $0.card, version: $0.version, cardList: home.cardList) }
        .onChange(of: returns) { open = nil }
        .sheet(isPresented: $showSettings, onDismiss: { home.again = nil }) { SettingsView(home: home, signOut: signOut) }
        .saveFailedAlert(portfolio, active: open == nil && openSet == nil)
    }

    private func setModel(_ id: String, name: String) -> SetModel {
        SetModel(id: id, name: name, portfolio: portfolio, list: home.cardList)
    }

    @ViewBuilder private var content: some View {
        if let problem = portfolio.problem {
            ContentUnavailableView("Your portfolio can't be opened", systemImage: "exclamationmark.triangle",
                                   description: Text("\(reason(problem)) Nothing was deleted."))
        } else if portfolio.entries.isEmpty {
            empty.safeAreaInset(edge: .top) { notice.padding(.horizontal, 16) }
        } else {
            grid
        }
    }

    private var notice: some View {
        SyncNotice(sync: home.sync) {
            home.signInAgain()
            showSettings = true
        }
    }

    /// A good moment to ask about scan results: nothing else wants the user's attention.
    private var mayAsk: Bool {
        let sync = home.sync, trade = home.scanner.model.trade
        return home.results.mayAsk && !sync.signedOut && sync.trouble == nil && !sync.isFirst && !trade.isOn && trade.cards.isEmpty && search.isEmpty
    }

    @ViewBuilder private var empty: some View {
        if home.sync.isFirst {
            // Not "no cards": they are on their way.
            ContentUnavailableView {
                if home.sync.running { ProgressView().controlSize(.large) } else { Image(systemName: "square.stack") }
                if home.sync.running || home.sync.trouble == nil && !home.sync.signedOut { Text("Getting your cards…") } else { Text("Your cards haven't come yet") }
            } description: {
                Text("You can scan meanwhile.")
            }
        } else {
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
                notice
                if ask, home.results.state.answer == nil, search.isEmpty { ScanResultsQuestion(results: home.results) }
                ValueView(portfolio: portfolio, history: home.history)
                LazyVGrid(columns: CardCell.columns(typeSize), spacing: 20, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                Button { open = entry } label: { CardCell(portfolio: portfolio, entry: entry, underSet: group.setName != nil, priceText: priceText) }
                                    .buttonStyle(.plain)
                            }
                        } header: {
                            if let name = group.setName {
                                SetHeader(key: group.id, name: name, shown: group.shown, total: group.total) { openSet = setModel(group.id, name: name) }
                            }
                        }
                    }
                }
                // A new grid with and without headers: one that got them later stopped pinning them when the sets were turned around.
                .id(order.sort == .set)
                // One line, so that there is room for it between the graph, which stays while searching, and the keyboard of a small phone.
                if groups.isEmpty { Text("No cards match “\(search)”").font(.headline).frame(maxWidth: .infinity).multilineTextAlignment(.center) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .searchable(text: $search, prompt: Text("Name, number or set"))
        .refreshable { await home.sync.sync() }
        .toolbar { SortMenu(order: $order) }
    }
}

extension Portfolio.Sort: SortChoice {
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
