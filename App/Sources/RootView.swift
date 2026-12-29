import SwiftUI

extension EnvironmentValues {
    /// Rises every time the app goes back to the scanner after being away: sheets close then, so that none covers it.
    @Entry var returns = 0
}

enum AppTab: String {
    case scan, portfolio
}

struct RootView: View {
    let app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = DebugScreens.tab
    @State private var returnToScanner = ReturnToScanner()
    @State private var returns = 0

    var body: some View {
        TabView(selection: $tab) {
            Tab("Scan", systemImage: "viewfinder", value: .scan) {
                ScanView(scanner: app.scanner)
            }
            Tab("Portfolio", systemImage: "square.stack", value: .portfolio) {
                PortfolioView(portfolio: app.portfolio, cardList: app.cardList) { tab = .scan }
            }
        }
        .environment(\.returns, returns)
        .onChange(of: returns) { closeTheRest() }
        // A camera screen is dark, whatever the rest of the app is.
        .preferredColorScheme(tab == .scan ? .dark : nil)
        .onChange(of: tab, initial: true) { app.scanner.visible = tab == .scan }
        .onChange(of: tab) { if tab != .scan { Task { await redrawTabBar() } } }
        .onChange(of: scenePhase, initial: true) {
            app.scanner.phase = scenePhase
            if scenePhase == .background { returnToScanner.enteredBackground(at: .now) }
            if scenePhase == .active, returnToScanner.becameActive(at: .now) {
                tab = .scan
                returns += 1
                // Ready to scan, not waiting for an answer about an old card.
                app.scanner.model.leaveChoices()
            }
        }
    }

    /// Whatever is still in front of the scanner and doesn't look at `returns`, such as an open menu. At once: the user wants to scan.
    private func closeTheRest() {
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
