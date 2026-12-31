import CoreGraphics
import Vision

/// Where things are on a card and in a camera frame. Frame rectangles are in pixels, origin bottom-left.
public enum CardGeometry {
    public static let aspect: CGFloat = 63.0 / 88.0
    /// Working size of a straightened card.
    static let size = CGSize(width: 720, height: 1006)
    // Vision regions: normalised, origin bottom-left.
    static let art = CGRect(x: 0.07, y: 0.50, width: 0.86, height: 0.40)
    static let full = CGRect(x: 0.03, y: 0.03, width: 0.94, height: 0.94)
    // The number is in the bottom-left corner since 2017, and bottom right before.
    static let numberLeft = CGRect(x: 0.02, y: 0.015, width: 0.50, height: 0.075)
    static let numberRight = CGRect(x: 0.48, y: 0.015, width: 0.51, height: 0.085)
    /// Where there is most text: the attacks or the rules, whatever the kind of card.
    static let text = CGRect(x: 0.04, y: 0.08, width: 0.92, height: 0.42)
    static let name = CGRect(x: 0.02, y: 0.86, width: 0.80, height: 0.13)
    /// Raise when `size`, `art` or `full` change: the index must then be rebuilt.
    static let version = 1
    static let visionRevision = VNGenerateImageFeaturePrintRequestRevision2

    /// The on-screen guide inside a frame.
    public static func guide(in frame: CGSize) -> CGRect {
        guard frame.height >= frame.width else { return largest(in: CGRect(origin: .zero, size: frame)) }
        let w = frame.width * 0.72, h = w / aspect
        return CGRect(x: (frame.width - w) / 2, y: (frame.height - h) / 2 + frame.height * 0.06, width: w, height: h)
    }

    /// The guide on screen: the largest card in `clear`, the part of a preview of size `view` that nothing covers
    /// (points, origin top-left). In a portrait frame it is never wider than that of `guide(in:)`.
    public static func guide(in frame: CGSize, view: CGSize, clear: CGRect) -> CGRect {
        let visible = visibleRect(frame: frame, view: view)
        guard view.width > 0, view.height > 0 else { return guide(in: frame) }
        let scale = view.width / visible.width
        let area = CGRect(x: visible.minX + clear.minX / scale, y: visible.maxY - clear.maxY / scale,
                          width: clear.width / scale, height: clear.height / scale)
            .intersection(CGRect(origin: .zero, size: frame))
        var width = min(area.width, area.height * aspect) * 0.96
        if frame.height > frame.width { width = min(width, frame.width * 0.72) }
        let height = width / aspect
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    private static func largest(in area: CGRect) -> CGRect {
        let w = min(area.width, area.height * aspect) * 0.88, h = w / aspect
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }

    /// The part of the frame that a preview of size `view` shows when it fills the view.
    public static func visibleRect(frame: CGSize, view: CGSize) -> CGRect {
        guard view.width > 0, view.height > 0 else { return CGRect(origin: .zero, size: frame) }
        let scale = max(view.width / frame.width, view.height / frame.height)
        let w = view.width / scale, h = view.height / scale
        return CGRect(x: (frame.width - w) / 2, y: (frame.height - h) / 2, width: w, height: h)
    }

    /// A frame rectangle in the coordinates of such a preview (points, origin top-left).
    public static func viewRect(for rect: CGRect, frame: CGSize, view: CGSize) -> CGRect {
        let visible = visibleRect(frame: frame, view: view), scale = view.width / visible.width
        return CGRect(x: (rect.minX - visible.minX) * scale, y: (visible.maxY - rect.maxY) * scale,
                      width: rect.width * scale, height: rect.height * scale)
    }
}
