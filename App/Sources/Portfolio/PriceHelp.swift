import SwiftUI

/// How a price follows from the condition or the grade, behind a question mark. In a header.
struct PriceHelpButton: View {
    let text: PriceHelpText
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
            HelpText(text: text.text)
                .frame(width: 268)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// The same text in the popover and the sheet: about what there is among the prices.
struct PriceHelpText {
    /// A price is worked out from a condition.
    var byCondition: Bool
    /// A price is for a grade.
    var byGrade: Bool

    init(_ worth: Portfolio.Worth?) { (byCondition, byGrade) = (worth?.calculated == true, worth?.sources.isEmpty == false) }

    var isEmpty: Bool { !byCondition && !byGrade }
    var text: String { ((byGrade ? [Self.grade] : []) + (byCondition ? [Self.condition] : [])).map { String(localized: $0) }.joined(separator: "\n\n") }

    private static let grade: LocalizedStringResource = "The price for a grade is what cards with the same grade from the same company sell for. It is renewed every few days, so it can be some days old. When there is none, the price is that of a card that isn't graded."
    private static let condition: LocalizedStringResource = "Cardmarket has one price for the card, whatever its condition. Worn cards usually sell for less, so for each condition the app takes a part of that price. It is only a guide: the real price can be a good deal higher or lower, especially for old cards."
}

/// An explanation, in a popover or a sheet. A header's style isn't taken along.
struct HelpText: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.body)
            // `.primary` would be the header's own, which is grey.
            .foregroundStyle(Color.primary)
            .textCase(nil)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// With text too large for a popover.
struct HelpSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                HelpText(text: text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
    }
}
