import SwiftUI

extension EnvironmentValues {
    /// Turns amounts into text in the currency that prices are shown in.
    @Entry var priceText = PriceText(currency: .euro)
    /// The companies that grade cards, for showing graded copies.
    @Entry var gradings = GradingList()
}

/// Puts them there. On its own, so that only what reads them is drawn again when they change, and nothing loses its state.
struct ShownPrices: ViewModifier {
    let currency: CurrencyModel
    let portfolio: Portfolio
    /// What is on the scanner, when that is what the user sees.
    let offer: () -> ScanModel.Offer?
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        content.environment(\.priceText, currency.priceText(locale))
            .environment(\.gradings, portfolio.gradings)
            .onChange(of: offer(), initial: true) { currency.hold(offer() != nil) }
    }
}
