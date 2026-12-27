import SwiftUI

struct PortfolioView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("No cards yet", systemImage: "square.stack",
                                   description: Text("The cards you add show up here."))
                .navigationTitle("Portfolio")
        }
    }
}
