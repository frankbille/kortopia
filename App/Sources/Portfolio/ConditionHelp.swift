import SwiftUI

/// What the steps mean, for somebody who asks.
struct ConditionHelp: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                Text("Look at both sides in good light. If you can't decide between two, choose the lower one.")
                    .foregroundStyle(.secondary)
                Section {
                    ForEach(CardCondition.allCases, id: \.self) { step in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(verbatim: step.name).font(.headline)
                                Text(verbatim: step.short).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Text(description(step)).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    Text("These are the steps Cardmarket uses. Prices in the app are the same whatever the condition.")
                }
            }
            .navigationTitle("Condition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
        // Half of an iPad on its side, or half a screen of very large text, shows next to nothing.
        .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad || typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }

    private func description(_ step: CardCondition) -> LocalizedStringResource {
        switch step {
        case .mint: "Perfect, even up close. Very few cards are."
        case .nearMint: "Looks new. A tiny white spot or two is fine, but no scratches."
        case .excellent: "A little wear that you see right away, such as white spots along the edges."
        case .good: "Clearly used without a sleeve: white edges, scratches or dirt, but no creases."
        case .lightPlayed: "Very worn all over, after a long time without a sleeve."
        case .played: "As worn as a card gets from being played with."
        case .poor: "Damaged by something other than play: torn, soaked or drawn on."
        }
    }
}
