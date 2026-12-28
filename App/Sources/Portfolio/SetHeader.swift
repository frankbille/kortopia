import SwiftUI

/// The header of a set in the portfolio. Nothing happens when it is tapped, so it doesn't look as if something would.
struct SetHeader: View {
    let name: String
    /// Copies shown, and copies owned of the set: more than are shown while searching.
    let shown: Int, total: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title.lineLimit(1)
                count
            }
            VStack(alignment: .leading, spacing: 2) {
                title.lineLimit(2).minimumScaleFactor(0.5)
                count
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        // VoiceOver's frame is the whole row. Before the backdrop, or it would be as large as that.
        .contentShape(.accessibility, .rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        // A tap on a pinned header must not open the card hidden under it, and a shape without a gesture lets it through.
        // Behind the text, so that VoiceOver doesn't take the header for a button.
        .background { Color.clear.contentShape(.rect).onTapGesture {}.accessibilityHidden(true) }
        .background { backdrop.accessibilityHidden(true) }
        // Closer to its own cards than to those of the set above.
        .padding(.bottom, -8)
    }

    private var title: some View { Text(verbatim: name).font(.headline) }

    private var count: some View {
        (shown < total ? Text("\(shown) of \(total) cards") : Text("\(total) cards"))
            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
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
