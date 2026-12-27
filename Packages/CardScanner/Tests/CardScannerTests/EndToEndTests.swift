import CoreImage
import CoreText
import Foundation
import Testing
import Vision
@testable import CardScanner

/// A made-up card: coloured shapes as artwork and a printed number where real cards have it.
private func drawCard(_ seed: Int, number: String, onRight: Bool = false) -> CGImage {
    let w = 720, h = 1006
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var state = UInt64(seed) &* 0x9E3779B97F4A7C15 | 1
    func random(_ limit: Int) -> CGFloat {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return CGFloat(state % UInt64(limit))
    }
    func color() -> CGColor { CGColor(red: random(100) / 100, green: random(100) / 100, blue: random(100) / 100, alpha: 1) }
    ctx.setFillColor(color())
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    for i in 0..<14 {
        ctx.setFillColor(color())
        let r = CGRect(x: 60 + random(450), y: 500 + random(300), width: 60 + random(150), height: 60 + random(150))
        if (i + seed) % 2 == 0 { ctx.fillEllipse(in: r) } else { ctx.fill(r) }
    }
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: onRight ? 360 : 20, y: 20, width: 340, height: 60))
    let text = NSAttributedString(string: number, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 34, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
    ])
    ctx.textPosition = CGPoint(x: onRight ? 500 : 40, y: 38)
    CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
    return ctx.makeImage()!
}

private let featurePrintAvailable = (try? CardRecognizer().fingerprints(drawCard(0, number: "001/099"))) != nil

/// One at a time: as many Vision requests at once as the Mac has cores wait for each other forever.
@Suite(.serialized) struct EndToEnd {
    /// The number in either corner, and the corner that is read first being the right or the wrong one.
    @Test(.enabled(if: featurePrintAvailable, "Vision's feature print is unavailable on this machine"),
          arguments: [(false, false), (true, true), (true, false), (false, true)])
    func recognisesADrawnCardInAFrame(printedRight: Bool, expectedRight: Bool) throws {
        let maker = CardRecognizer()
        var cards: [Card] = [], values: [Float] = [], images: [CGImage] = []
        for i in 1...4 {
            let image = drawCard(i, number: "00\(i)/099", onRight: printedRight)
            let p = try maker.fingerprints(image)
            cards.append(Card(id: "en/\(i)", name: "\(i)", number: "\(i)", setID: "s", setName: "Set", official: 99,
                              refs: ["\(i)"], printed: "\(i)/99", numberOnRight: expectedRight))
            values += p.art + p.full
            images.append(image)
        }
        let index = try CardIndex(cards: cards, values: values, dim: values.count / cards.count / 2)

        let size = CGRect(x: 0, y: 0, width: 1080, height: 1920), guide = CardGeometry.guide(in: size.size)
        let shown = CIImage(cgImage: images[2])
        let frame = shown
            .transformed(by: CGAffineTransform(scaleX: guide.width / shown.extent.width, y: guide.height / shown.extent.height))
            .transformed(by: CGAffineTransform(translationX: guide.minX, y: guide.minY))
            .composited(over: CIImage(color: .gray)).cropped(to: size)

        let recognizer = CardRecognizer(index: index)
        recognizer.warmUp()
        let result = try recognizer.recognize(frame: frame)
        #expect(result.candidates.first?.card == cards[2])
        #expect(result.confirmed == cards[2])

        var tracker = ScanTracker(), accepted: Card?
        for _ in 0..<ScanTracker.artFrames {
            if case .accept(let c, _) = tracker.feed(result, numberOnly: index.numberOnly, now: 0) { accepted = c }
        }
        #expect(accepted == cards[2])
    }
}
