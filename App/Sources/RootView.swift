import SwiftUI

enum AppTab: String {
    case scan, portfolio
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = DebugLaunch.screen.flatMap(AppTab.init) ?? .scan
    @State private var returnToScanner = ReturnToScanner()

    var body: some View {
        TabView(selection: $tab) {
            Tab("Scan", systemImage: "viewfinder", value: .scan) { ScanView() }
            Tab("Portfolio", systemImage: "square.stack", value: .portfolio) { PortfolioView() }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { returnToScanner.enteredBackground(at: .now) }
            if scenePhase == .active, returnToScanner.becameActive(at: .now) { tab = .scan }
        }
    }
}
