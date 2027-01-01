import SwiftUI

/// The names that some prices must be shown with, as small links. Nothing when none of these prices needs one.
struct PriceCredits: View {
    /// Who the prices on the screen come from: see `Portfolio.Worth.sources`.
    let sources: Set<String>
    var font = Font.caption

    var body: some View {
        ForEach(PriceCredit.of(sources)) { credit in
            Link(destination: credit.page) {
                Text("\(Text(text(credit))) \(Image(systemName: "arrow.up.right"))").imageScale(.small).multilineTextAlignment(.leading)
                .font(font)
                // `.secondary` would be fainter still in a footer, which is grey already.
                .foregroundStyle(Color.secondary)
                // Easier to hit, without taking more room.
                .padding(.vertical, 12)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(text(credit)))
            .padding(.vertical, -12)
        }
    }

    /// The text is English in every language, and read aloud as that.
    private func text(_ credit: PriceCredit) -> AttributedString {
        var text = AttributedString(credit.text)
        text.languageIdentifier = "en"
        return text
    }
}
