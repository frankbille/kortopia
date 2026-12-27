import CardScanner
import SwiftUI

struct ResultPanel: View {
    let model: ScanModel

    var body: some View {
        switch model.state {
        case .idle:
            message("viewfinder", Text("Point the camera at a card"))
        case .looking:
            message("sparkle.magnifyingglass", Text("Looking…"))
        case .unknownSet(let number):
            message("questionmark.square.dashed", Text("\(padded(number)): that set isn't in Kortopia yet"))
        case .failed(let reason):
            message("exclamationmark.triangle", Text("The scanner couldn't start"), detail: reason)
        case .choose(let cards):
            chooser(cards)
        case .found(let result):
            FoundPanel(model: model, result: result)
        }
    }

    private func message(_ symbol: String, _ text: Text, detail: String? = nil) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            text.font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            if let detail { Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).lineLimit(3) }
        }
        .padding(20)
    }

    private func chooser(_ cards: [Card]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Which one is it?").font(.headline).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                leaveButton
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(cards) { card in
                        Button { model.preview(card) } label: {
                            VStack(spacing: 3) {
                                CardImageView(card).frame(width: 90, height: 126)
                                Text(card.displayNumber).font(.caption.bold())
                                Text(card.setName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 100)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: "\(card.name), \(card.setName), \(card.displayNumber)"))
                        .accessibilityHint(Text("Shows a larger picture"))
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The way out of the choices, which nothing the camera sees takes away.
    private var leaveButton: some View {
        Button("Keep scanning") { model.leaveChoices() }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            // Easy to hit: taps just above and below count too, without a taller header.
            .background {
                Color.clear.frame(height: 44).contentShape(.rect).onTapGesture { model.leaveChoices() }.accessibilityHidden(true)
            }
    }

    /// The number as printed on cards: "12/86" is "012/086".
    private func padded(_ number: String) -> String {
        number.split(separator: "/").map { Int($0).map { String(format: "%03d", $0) } ?? String($0) }.joined(separator: "/")
    }
}
