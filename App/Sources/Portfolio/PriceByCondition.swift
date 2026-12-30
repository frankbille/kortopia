import KortopiaKit
import SwiftUI

/// How the worth of an entry follows from the condition of its copies. Nothing when it is the price as it is.
struct PriceByCondition: View {
    let portfolio: Portfolio
    let entry: PortfolioEntry
    /// Shows the explanation as a sheet. The screen presents it: a header can go away under it.
    let showHelp: () -> Void
    @State private var help = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText

    var body: some View {
        let parts = portfolio.parts(of: entry)
        if !parts.isEmpty, let worth = portfolio.worth(of: entry) {
            Section {
                ForEach(parts, id: \.code) { part in
                    let title = entry.quantity > 1 ? CardCondition.counted(.init(code: part.code, count: part.count)) : CardCondition.name(part.code)
                    row(Text(verbatim: title), part.worth, priceText.explanation(part))
                }
                if entry.quantity > 1 { row(Text("All \(entry.quantity) cards"), worth, nil) }
            } header: {
                header
            }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Price by condition")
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

    private func row(_ title: Text, _ worth: Portfolio.Worth, _ explanation: String?) -> some View {
        LabeledContent {
            // With large text it is under the title.
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing) {
                Text(verbatim: priceText.worth(worth)).foregroundStyle(.primary).monospacedDigit()
                if let explanation { Text(verbatim: explanation).font(.caption).monospacedDigit() }
            }
        } label: {
            title
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: [priceText.spoken(worth), explanation].compactMap(\.self).joined(separator: ", ")))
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
