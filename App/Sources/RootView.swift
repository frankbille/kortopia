import SwiftUI

extension EnvironmentValues {
    /// Rises every time the app goes back to the scanner after being away: sheets close then, so that none covers it.
    @Entry var returns = 0
    /// Of the signed-in user, for where they are shown.
    @Entry var username = ""
}

enum AppTab: String {
    case scan, portfolio
}

struct RootView: View {
    let app: AppModel

    var body: some View {
        if let home = app.home {
            HomeView(home: home) { await app.signOut() }
                .environment(home.images)
                .environment(home.sync)
                .environment(home.picture)
                .environment(\.username, home.account.user.username)
                // Nothing on the screen is kept from one user to the next.
                .id(ObjectIdentifier(home))
        } else if let signIn = app.signIn {
            SignInView(model: signIn)
        }
    }
}

private struct HomeView: View {
    let home: Home
    let signOut: () async -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = DebugScreens.tab
    @State private var returnToScanner = ReturnToScanner()
    @State private var returns = 0

    var body: some View {
        TabView(selection: $tab) {
            Tab("Scan", systemImage: "viewfinder", value: .scan) {
                #if DEBUG
                if DebugLaunch.screen == "search-bench" { SearchBenchView() } else { ScanView(scanner: home.scanner) }
                #else
                ScanView(scanner: home.scanner)
                #endif
            }
            Tab("Portfolio", systemImage: "square.stack", value: .portfolio) {
                PortfolioView(home: home, signOut: signOut) { tab = .scan }
            }
            // The only thing the scanner says about it.
            .badge(home.sync.signedOut ? Text(verbatim: "!") : nil)
        }
        .environment(\.returns, returns)
        .onChange(of: returns) { closeTheRest() }
        // A camera screen is dark, whatever the rest of the app is.
        .preferredColorScheme(tab == .scan ? .dark : nil)
        .onChange(of: tab, initial: true) { home.scanner.visible = tab == .scan }
        .onChange(of: tab) { if tab != .scan { Task { await redrawTabBar() } } }
        .onChange(of: scenePhase, initial: true) {
            home.scanner.phase = scenePhase
            if scenePhase == .background {
                returnToScanner.enteredBackground(at: .now)
                home.enteredBackground()
            }
            guard scenePhase == .active else { return }
            home.becameActive()
            if returnToScanner.becameActive(at: .now) {
                tab = .scan
                returns += 1
                // Ready to scan, not waiting for an answer about an old card, nor in the middle of an old trade.
                home.scanner.model.leaveChoices()
                home.scanner.model.setTrading(false)
            }
        }
        .task { await home.sync.watchConnection() }
        // For letting go of its camera where another one is used.
        .environment(home.scanner)
        .modifier(ShownPrices(currency: home.currency, portfolio: home.portfolio) { tab == .scan ? home.scanner.model.offer : nil })
    }

    /// Whatever is still in front of the scanner and doesn't look at `returns`, such as an open menu. At once: the user wants to scan.
    /// Except when they are signing in again, which can have taken them to another app for a code.
    private func closeTheRest() {
        guard home.again == nil else { return }
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        windows.first?.rootViewController?.dismiss(animated: false)
    }

    /// The glass of the tab bar takes its shade from what is behind it, and can stay as dark as the scan screen made it
    /// over a light screen with little content. Hiding it for a moment makes it look again; only once the screen it came to
    /// is laid out, or the search field moves out of sight.
    private func redrawTabBar() async {
        try? await Task.sleep(for: .milliseconds(100))
        func find(_ controller: UIViewController?) -> UITabBarController? {
            guard let controller else { return nil }
            return controller as? UITabBarController ?? controller.children.lazy.compactMap { find($0) }.first
        }
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        guard let tabs = find(windows.first?.rootViewController) else { return }
        tabs.setTabBarHidden(true, animated: false)
        try? await Task.sleep(for: .milliseconds(30))
        tabs.setTabBarHidden(false, animated: false)
    }
}
