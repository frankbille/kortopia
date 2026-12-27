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
    static let number = CGRect(x: 0.02, y: 0.015, width: 0.50, height: 0.075)
    /// Raise when `size`, `art` or `full` change: the index must then be rebuilt.
    static let version = 1
    static let visionRevision = VNGenerateImageFeaturePrintRequestRevision2

    /// The on-screen guide inside a frame.
    public static func guide(in frame: CGSize) -> CGRect {
        guard frame.height >= frame.width else { return largest(in: CGRect(origin: .zero, size: frame)) }
        let w = frame.width * 0.72, h = w / aspect
        return CGRect(x: (frame.width - w) / 2, y: (frame.height - h) / 2 + frame.height * 0.06, width: w, height: h)
    }

    /// The guide when only `visible` of the frame is on screen.
    public static func guide(in frame: CGSize, visible: CGRect) -> CGRect {
        let usual = guide(in: frame)
        // A tall phone screen shows the whole height of a portrait frame and cuts off the sides.
        if frame.height > frame.width, visible.height > frame.height - 1, visible.insetBy(dx: -1, dy: -1).contains(usual) {
            return usual
        }
        return largest(in: visible.intersection(CGRect(origin: .zero, size: frame)))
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
