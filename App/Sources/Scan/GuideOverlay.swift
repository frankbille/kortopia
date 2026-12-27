import SwiftUI

/// The outline of a card to hold the card in, with the surroundings dimmed.
struct GuideOverlay: View {
    let rect: CGRect
    let found: Bool

    var body: some View {
        let radius = rect.width * 0.048
        ZStack {
            Canvas { context, size in
                var path = Path(CGRect(origin: .zero, size: size))
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
                context.fill(path, with: .color(.black.opacity(0.4)), style: FillStyle(eoFill: true))
            }
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(found ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.85)), lineWidth: found ? 6 : 3)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
