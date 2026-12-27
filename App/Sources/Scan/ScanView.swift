import SwiftUI

struct ScanView: View {
    var body: some View {
        ContentUnavailableView("Scan a card", systemImage: "viewfinder",
                               description: Text("Point the camera at a card to add it to your portfolio."))
    }
}
