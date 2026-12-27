import CoreGraphics
import Testing
@testable import CardScanner

/// A blue card with the parts of a stamp on it. `cx` and `cy` are the middle of the head, from the top left.
private func drawing(cx: Double = 0.86, cy: Double = 0.49, head: Bool = true, ears: Bool = true, digits: Bool = true,
                     background: (Double, Double, Double) = (0.3, 0.6, 0.9)) -> CGImage {
    let w = 720.0, h = 1006.0
    let context = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    func fill(_ color: (Double, Double, Double)) { context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1) }
    /// Offsets and sizes in card widths, down being positive.
    func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) {
        context.fillEllipse(in: CGRect(x: (cx + x - rx) * w, y: h - cy * h - (y + ry) * w, width: 2 * rx * w, height: 2 * ry * w))
    }
    fill(background)
    context.fill(CGRect(x: 0, y: 0, width: w, height: h))
    fill((1, 0.87, 0))
    if head { oval(0, 0, 0.074, 0.060) }
    if ears {
        for side in [-1.0, 1] {
            oval(side * 0.062, -0.050, 0.022, 0.022)
            fill((0.1, 0.1, 0.1))
            oval(side * 0.096, -0.090, 0.022, 0.022)
            fill((1, 0.87, 0))
        }
    }
    if digits {
        fill((0.9, 0.1, 0.1))
        oval(-0.053, 0.016, 0.010, 0.015)
        oval(0.055, 0.016, 0.010, 0.015)
    }
    return context.makeImage()!
}

struct Stamp {
    @Test(arguments: [(0.86, 0.49), (0.13, 0.42), (0.80, 0.56)])
    func isFoundOnEitherSide(cx: Double, cy: Double) {
        #expect(StampDetector.find(in: drawing(cx: cx, cy: cy)))
    }

    @Test func needsAllItsParts() {
        #expect(!StampDetector.find(in: drawing(head: false)))
        #expect(!StampDetector.find(in: drawing(ears: false)))
        #expect(!StampDetector.find(in: drawing(digits: false)))
    }

    @Test func isNotFoundWhereEverythingIsAsYellow() {
        #expect(!StampDetector.find(in: drawing(background: (1, 0.87, 0))))
    }
}
