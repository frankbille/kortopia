import SwiftUI

/// How a price follows from the condition, behind a question mark. In a header.
struct PriceHelpButton: View {
    /// Shows the explanation as a sheet, with text too large for a popover. The page presents it: a header can go away under it.
    let showHelp: () -> Void
    @State private var help = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button {
            if typeSize.isAccessibilitySize { showHelp() } else { help = true }
        } label: {
            Image(systemName: "questionmark.circle")
                // Apart from the title also with very large text.
                .padding(.horizontal, 4)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        // Large enough to hit, without making the header taller.
        .padding(.vertical, -13)
        .accessibilityLabel(Text("How the price is worked out"))
        .popover(isPresented: $help) {
            PriceByConditionText()
                .frame(width: 268)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// The same text in the popover and the sheet. A header's style isn't taken along.
private struct PriceByConditionText: View {
    var body: some View {
        Text("Cardmarket has one price for the card, whatever its condition. Worn cards usually sell for less, so for each condition the app takes a part of that price. It is only a guide: the real price can be a good deal higher or lower, especially for old cards.")
            .font(.body)
            // `.primary` would be the header's own, which is grey.
            .foregroundStyle(Color.primary)
            .textCase(nil)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// With text too large for a popover.
struct PriceByConditionHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                PriceByConditionText()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
    }
}
