import SwiftUI

extension View {
    /// Says that a change to the portfolio was not saved. `active`: false while a sheet on top says it instead.
    func saveFailedAlert(_ portfolio: Portfolio, active: Bool = true) -> some View {
        alert("Not saved", isPresented: Binding(get: { active && portfolio.saveFailed }, set: { portfolio.saveFailed = $0 })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your portfolio was not changed. Try again.")
        }
    }
}
