import KortopiaKit
import SwiftUI

/// Tips down towards the side that is worth more, with the difference as a weight on that end. It never says whether that is fair.
struct Seesaw: View {
    let ours: Trade.Comparison.Half, theirs: Trade.Comparison.Half
    /// The low one of the phone's panel.
    var flat = false
    @State private var weight: CGFloat = 0
    @Environment(\.priceText) private var priceText
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let difference = priceText.difference(ours.cents, theirs.cents)
        let empty = ours.rows.isEmpty && theirs.rows.isEmpty
        let heavier: TradeCard.Side? = empty || difference == 0 ? nil : difference > 0 ? .ours : .theirs
        let larger = max(ours.cents, theirs.cents)
        let share = larger > 0 ? min(1, Double(abs(ours.cents - theirs.cents)) / Double(larger)) : 0
        let degrees = heavier == nil ? 0 : (flat ? 0.8 + 1.6 * share : 3 + 7 * share)
        let amount = priceText.inShownCurrency(abs(difference))
        GeometryReader { geometry in
            let width = geometry.size.width, height = geometry.size.height
            let half = width * 0.46
            let pivot: CGFloat = flat ? 8 : 14
            // Room under the beam for the low end.
            let drop: CGFloat = flat ? 10 : 40
            let middle = height - drop
            // A wide beam tips a little less, so that it stays in its place.
            let angle = flat ? degrees : min(degrees, atan((drop - 3) / half) * 180 / .pi)
            let slope = tan(angle * .pi / 180)
            let weightHeight: CGFloat = flat ? 24 : 34
            let x = heavier == nil ? width / 2
                : heavier == .ours ? width / 2 - half + weight / 2 : width / 2 + half - weight / 2
            let bottom = heavier == nil ? middle - 4 : middle + max(0, half - weight + weightHeight / 2) * slope - 4
            ZStack {
                Triangle().fill(.gray)
                    .frame(width: pivot + 2, height: pivot)
                    .position(x: width / 2, y: middle + pivot / 2 + 1)
                HStack(spacing: 0) {
                    TradeCard.Side.ours.color
                    TradeCard.Side.theirs.color
                }
                .frame(width: half * 2, height: flat ? 4 : 6)
                .clipShape(.capsule)
                // Clockwise lowers the right end.
                .rotationEffect(.degrees(heavier == .ours ? -angle : angle))
                .position(x: width / 2, y: middle)
                if !empty {
                    Text(verbatim: heavier == nil ? amount : "+\(amount)")
                        .font(flat ? .subheadline.bold() : .title3.bold()).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.4)
                        .foregroundStyle(.black)
                        .padding(.horizontal, flat ? 10 : 14)
                        .frame(height: weightHeight)
                        .background(heavier?.color ?? Color(white: 0.7), in: .capsule)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: width * 0.7)
                        .fixedSize(horizontal: true, vertical: false)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { weight = $0 }
                        .position(x: x, y: max(bottom, weightHeight) - weightHeight / 2)
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.35), value: degrees)
            .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.35), value: heavier)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(heavier == .ours ? Text("Your cards are worth \(amount) more")
                            : heavier == .theirs ? Text("The other person's cards are worth \(amount) more")
                            : Text("Both sides are worth the same"))
        .accessibilityHidden(empty)
    }
}

private nonisolated struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
