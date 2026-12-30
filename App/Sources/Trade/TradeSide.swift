import KortopiaKit
import SwiftUI

/// Ours is always left and in the app's colour, theirs right and violet.
extension TradeCard.Side {
    var color: Color { self == .ours ? .accentColor : Color("OtherSide") }
    /// On the screen and for VoiceOver.
    var name: String { self == .ours ? String(localized: "Your cards") : String(localized: "Their cards") }
    /// The way its cards are moved.
    var arrow: String { self == .ours ? "arrow.right" : "arrow.left" }
}

extension View {
    /// In a rectangle of the screen.
    func placed(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
    }
}

/// The user's own picture, else the first letter of their name, else a person. Never an empty circle.
struct UserBadge: View {
    let size: CGFloat
    @Environment(UserPicture.self) private var picture
    @Environment(\.username) private var username

    var body: some View {
        Group {
            if let image = picture.image {
                Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: size, height: size).clipShape(.circle)
            } else {
                Badge(letter: username.first, color: .accentColor, size: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A letter in a circle, or a person without one.
private struct Badge: View {
    let letter: Character?
    let color: Color
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let letter {
                Text(verbatim: letter.uppercased())
            } else {
                Image(systemName: "person.fill")
            }
        }
        .font(.system(size: size / 2, weight: .bold))
        // The colours are light on a dark screen and dark on a light one.
        .foregroundStyle(colorScheme == .dark ? .black : .white)
        .frame(width: size, height: size)
        .background(color, in: .circle)
    }
}

/// Whose side it is: the user, or somebody else.
struct SideBadge: View {
    let side: TradeCard.Side
    var size: CGFloat = 30
    @Environment(UserPicture.self) private var picture

    var body: some View {
        Group {
            if side == .ours {
                UserBadge(size: size)
                    // A picture doesn't have the side's colour by itself.
                    .overlay { if picture.image != nil { Circle().strokeBorder(side.color, lineWidth: 2) } }
            } else {
                Badge(letter: nil, color: side.color, size: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Whose side it is, what it is worth, and how many cards that is. Theirs is mirrored.
struct SideTotal: View {
    let side: TradeCard.Side
    let half: Trade.Comparison.Half
    var font = Font.title2.bold()
    var nameFont = Font.headline
    /// Of the list that can be opened from here. Nil where there is none.
    var open: Bool?
    @Environment(\.priceText) private var priceText

    var body: some View {
        let ours = side == .ours
        HStack(spacing: 8) {
            if ours { SideBadge(side: side) }
            VStack(alignment: ours ? .leading : .trailing, spacing: 0) {
                HStack(spacing: 3) {
                    if !ours { chevron }
                    Text(verbatim: side.name).font(nameFont).lineLimit(1).minimumScaleFactor(0.7)
                    if ours { chevron }
                }
                Text(verbatim: total).font(font).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                Text(verbatim: counted).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: ours ? .leading : .trailing)
            if !ours { SideBadge(side: side) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: side.name))
        .accessibilityValue(Text(verbatim: "\(total), \(counted.replacing(" · ", with: ", "))"))
    }

    @ViewBuilder private var chevron: some View {
        if let open {
            Image(systemName: open ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
        }
    }

    private var total: String { priceText.euro(Double(half.cents) / 100) }

    private var counted: String {
        let cards = String(localized: "\(half.rows.count) cards")
        return half.unpriced > 0 ? "\(cards) · \(String(localized: "\(half.unpriced) without a price"))" : cards
    }
}
