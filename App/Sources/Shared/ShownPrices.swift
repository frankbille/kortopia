import SwiftUI

extension EnvironmentValues {
    /// Turns amounts into text in the currency that prices are shown in.
    @Entry var priceText = PriceText(currency: .euro)
}

/// Puts it there. On its own, so that only what reads it is drawn again when the currency changes, and nothing loses its state.
struct ShownPrices: ViewModifier {
    let currency: CurrencyModel
    /// What is on the scanner, when that is what the user sees.
    let offer: () -> ScanModel.Offer?
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        content.environment(\.priceText, currency.priceText(locale))
            .onChange(of: offer(), initial: true) { currency.hold(offer() != nil) }
    }
}
