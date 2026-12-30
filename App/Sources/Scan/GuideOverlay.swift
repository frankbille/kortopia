import SwiftUI

/// The outline of a card to hold the card in, with the surroundings dimmed.
struct GuideOverlay: View {
    let rect: CGRect
    /// The colour of the outline when a card was found. Nil: none was.
    let found: AnyShapeStyle?
    /// Not while something is in front of the camera, whose edges it would stick out of.
    var outlined = true

    var body: some View {
        let radius = rect.width * 0.048
        ZStack {
            Canvas { context, size in
                var path = Path(CGRect(origin: .zero, size: size))
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
                context.fill(path, with: .color(.black.opacity(0.4)), style: FillStyle(eoFill: true))
            }
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(found ?? AnyShapeStyle(.white.opacity(0.85)), lineWidth: found == nil ? 3 : 6)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .opacity(outlined ? 1 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
