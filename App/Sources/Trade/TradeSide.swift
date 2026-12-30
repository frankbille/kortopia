import KortopiaKit
import SwiftUI

/// Ours is always left and in the app's colour, theirs right and violet.
extension TradeCard.Side {
    var color: Color { self == .ours ? .accentColor : Color("OtherSide") }
    /// For VoiceOver.
    var name: String { self == .ours ? String(localized: "Your cards") : String(localized: "The other person's cards") }
    /// The way its cards are moved.
    var arrow: String { self == .ours ? "arrow.right" : "arrow.left" }
}

extension View {
    /// In a rectangle of the screen.
    func placed(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}

/// Whose side it is: the user's first letter, or somebody else.
struct SideBadge: View {
    let side: TradeCard.Side
    let username: String

    var body: some View {
        Group {
            if side == .ours, let letter = username.first {
                Text(verbatim: letter.uppercased())
            } else {
                Image(systemName: "person.fill")
            }
        }
        .font(.system(size: 15, weight: .bold))
        .foregroundStyle(.black)
        .frame(width: 30, height: 30)
        .background(side.color, in: .circle)
        .accessibilityHidden(true)
    }
}

/// What a side is worth, and how many cards that is. Theirs is mirrored.
struct SideTotal: View {
    let side: TradeCard.Side
    let half: Trade.Comparison.Half
    let username: String
    var font = Font.title2.bold()
    @Environment(\.priceText) private var priceText

    var body: some View {
        let ours = side == .ours
        HStack(spacing: 8) {
            if ours { SideBadge(side: side, username: username) }
            VStack(alignment: ours ? .leading : .trailing, spacing: 0) {
                Text(verbatim: total).font(font).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                Text(verbatim: counted).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: ours ? .leading : .trailing)
            if !ours { SideBadge(side: side, username: username) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: side.name))
        .accessibilityValue(Text(verbatim: "\(total), \(counted.replacing(" · ", with: ", "))"))
    }

    private var total: String { priceText.euro(Double(half.cents) / 100) }

    private var counted: String {
        let cards = String(localized: "\(half.rows.count) cards")
        return half.unpriced > 0 ? "\(cards) · \(String(localized: "\(half.unpriced) without a price"))" : cards
    }
}
