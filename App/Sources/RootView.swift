import SwiftUI

enum AppTab: String {
    case scan, portfolio
}

struct RootView: View {
    let app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = DebugScreens.tab
    @State private var returnToScanner = ReturnToScanner()

    var body: some View {
        TabView(selection: $tab) {
            Tab("Scan", systemImage: "viewfinder", value: .scan) {
                ScanView(scanner: app.scanner)
            }
            Tab("Portfolio", systemImage: "square.stack", value: .portfolio) {
                PortfolioView(portfolio: app.portfolio) { tab = .scan }
            }
        }
        // A camera screen is dark, whatever the rest of the app is.
        .preferredColorScheme(tab == .scan ? .dark : nil)
        .onChange(of: tab, initial: true) { app.scanner.visible = tab == .scan }
        .onChange(of: scenePhase, initial: true) {
            app.scanner.phase = scenePhase
            if scenePhase == .background { returnToScanner.enteredBackground(at: .now) }
            if scenePhase == .active, returnToScanner.becameActive(at: .now) { tab = .scan }
        }
    }
}
