import SwiftUI

/// The header of a set in the portfolio. It opens the set.
struct SetHeader: View {
    /// Language and set id.
    let key: String
    let name: String
    /// Copies shown, and copies owned of the set: more than are shown while searching.
    let shown: Int, total: Int
    let open: () -> Void

    var body: some View {
        // The whole row is the button, so a tap on a pinned header never opens the card hidden under it.
        Button(action: open) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title.lineLimit(1)
                    if let label { label.lineLimit(1) }
                    count
                }
                VStack(alignment: .leading, spacing: 2) {
                    title.lineLimit(2).minimumScaleFactor(0.5)
                    if let label { label }
                    count
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // VoiceOver's frame is the whole row. Before the backdrop, or it would be as large as that.
        .contentShape(.accessibility, .rect)
        .accessibilityAddTraits(.isHeader)
        .background { backdrop.accessibilityHidden(true) }
        // Closer to its own cards than to those of the set above.
        .padding(.bottom, -8)
    }

    private var title: some View { Text.name(name, in: CardLabel.language(of: key)).font(.headline) }

    /// Of a set in another language than English.
    private var label: Text? {
        CardLabel.set(key).map { Text(verbatim: $0).font(.subheadline).foregroundStyle(.secondary) }
    }

    private var count: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            (shown < total ? Text("\(shown) of your \(total) cards") : Text("\(total) cards"))
                .monospacedDigit().lineLimit(1)
            Image(systemName: "chevron.forward").imageScale(.small).accessibilityHidden(true)
        }
        .font(.subheadline).foregroundStyle(.secondary)
    }

    /// Hides the cards that scroll under the header, also behind the navigation bar. Only while it is pinned at the top:
    /// anywhere else it would cover what is above.
    private var backdrop: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.background)
            LinearGradient(colors: [Color(.systemBackground), Color(.systemBackground).opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 8)
        }
        .padding(EdgeInsets(top: -300, leading: -20, bottom: -8, trailing: -20))
        // After the padding, so that the frame is the header's own and not the larger one that is drawn.
        .visualEffect { content, proxy in
            content.opacity(proxy.frame(in: .scrollView(axis: .vertical)).minY <= 0.5 ? 1 : 0)
        }
        .allowsHitTesting(false)
    }
}
