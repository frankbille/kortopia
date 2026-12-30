import SwiftUI

/// In place of the scanner's result while the cards that it needs come for the first time.
struct FetchingCards: View {
    let fetching: KnownCards.Fetching
    /// Why nothing comes.
    let trouble: String?
    /// In trade mode, where there is less room.
    var small = false

    var body: some View {
        VStack(spacing: small ? 8 : 14) {
            Text("Fetching the cards").font(small ? .headline : .title3.weight(.semibold)).multilineTextAlignment(.center)
            if let reason {
                Text(verbatim: reason).font(small ? .caption : .subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .lineLimit(small ? 2 : 4).minimumScaleFactor(0.7)
            } else {
                Group {
                    if let share = fetching.share { ProgressView(value: share) } else { ProgressView().progressViewStyle(.linear) }
                }
                .frame(maxWidth: 240)
                .accessibilityLabel(Text("Fetching the cards"))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, small ? 8 : 20)
    }

    private var reason: String? {
        fetching.serverHasNone ? String(localized: "The server has no cards for the scanner yet.") : trouble
    }
}
