import CoreImage
import CoreText
import Foundation
import Testing
import Vision
@testable import CardScanner

/// The lookups `CardRecognizer.recognize` does beyond the picture search, tested through `recognize` itself
/// with a small drawn index of invented cards: every read number is looked up, only four-digit (Gem Pack)
/// numbers may confirm, the Chinese twin is the most alike one, the `without` set is respected, and a
/// looked-up card too far behind the best match is not used. No real card data or photos are used.

/// A made-up card: coloured shapes as artwork, a printed number where real cards have it, and optionally
/// lines of text where the attacks would be.
private func drawCard(_ seed: Int, number: String, onRight: Bool = false, text: [String] = []) -> CGImage {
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
    if !text.isEmpty {
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 30, y: 430 - 50 * (text.count - 1) - 10, width: 660, height: 50 * text.count + 20))
        for (i, line) in text.enumerated() {
            let attributed = NSAttributedString(string: line, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("PingFang SC" as CFString, 36, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
            ])
            ctx.textPosition = CGPoint(x: 40, y: 430 - 50 * i)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
        }
    }
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: onRight ? 360 : 20, y: 20, width: 340, height: 60))
    let attributed = NSAttributedString(string: number, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 34, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
    ])
    ctx.textPosition = CGPoint(x: onRight ? 500 : 40, y: 38)
    CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
    return ctx.makeImage()!
}

private let featurePrintAvailable = (try? CardRecognizer().fingerprints(drawCard(0, number: "001/099"))) != nil

/// A deterministic unit vector, blended into a card's fingerprints to set its similarity to the frame.
private func noise(_ dim: Int, seed: UInt64) -> [Float] {
    var state = seed &* 0x9E3779B97F4A7C15 | 1
    func next() -> Float {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Float(state % 2000) / 1000 - 1
    }
    let v = (0..<dim).map { _ in next() }
    let norm = sqrt(v.reduce(0) { $0 + $1 * $1 })
    return v.map { $0 / norm }
}

/// `weight` of the frame's own fingerprints, the rest noise, renormalised: a card this alike to the frame.
private func blend(_ q: [Float], _ weight: Float, _ n: [Float]) -> [Float] {
    let v = zip(q, n).map { weight * $0 + sqrt(max(0, 1 - weight * weight)) * $1 }
    let norm = sqrt(v.reduce(0) { $0 + $1 * $1 })
    return v.map { $0 / norm }
}

/// The frame the recogniser sees, and the fingerprints of the crop it looks at. The guide crop wins over the
/// straightened one for these frames, so these are the fingerprints `recognize` compares with.
private struct Drawn {
    let frame: CIImage, art: [Float], full: [Float], dim: Int
}

private func drawn(_ image: CGImage, _ maker: CardRecognizer) throws -> Drawn {
    let size = CGRect(x: 0, y: 0, width: 1080, height: 1920), guide = CardGeometry.guide(in: size.size)
    let shown = CIImage(cgImage: image)
    let frame = shown
        .transformed(by: CGAffineTransform(scaleX: guide.width / shown.extent.width, y: guide.height / shown.extent.height))
        .transformed(by: CGAffineTransform(translationX: guide.minX, y: guide.minY))
        .composited(over: CIImage(color: .gray)).cropped(to: size)
    let p = try maker.fingerprints(maker.render(frame.cropped(to: guide)))
    return Drawn(frame: frame, art: p.art, full: p.full, dim: p.art.count)
}

private func card(_ id: String, _ language: String, _ printed: String, set: String = "s", official: Int = 165) -> Card {
    Card(id: "\(language)/\(id)", name: "宝可梦\(id)", number: id, setID: set, setName: "Set", official: official, printed: printed)
}

/// Three cards with the very picture in view, and a fourth nearly as alike, ranked below them.
private struct RankedFourth {
    let recognizer: CardRecognizer, frame: CIImage, decoys: [Card], fourth: Card
}

private func rankedFourth(_ seed: Int, number: String, text: [String], fourthPrinted: String, official: Int = 165,
                          art: Float, full: Float) throws -> RankedFourth {
    let maker = CardRecognizer()
    let d = try drawn(drawCard(seed, number: number, text: text), maker)
    let decoys = [card("d1", "zh-cn", "1/165"), card("d2", "zh-cn", "2/165"), card("d3", "zh-cn", "3/165")]
    let fourth = card("t", "zh-cn", fourthPrinted, official: official)
    let tArt = blend(d.art, art, noise(d.dim, seed: UInt64(seed * 10 + 1)))
    let tFull = blend(d.full, full, noise(d.dim, seed: UInt64(seed * 10 + 2)))
    var values: [Float] = []
    for _ in decoys { values += d.art + d.full }
    values += tArt + tFull
    let index = try CardIndex(cards: decoys + [fourth], values: values, dim: d.dim)
    let recognizer = CardRecognizer(index: index)
    recognizer.warmUp()
    return RankedFourth(recognizer: recognizer, frame: d.frame, decoys: decoys, fourth: fourth)
}

@Suite(.serialized) struct RecognizerLookup {
    /// A regular number read on the card is looked up in the index too, not only four-digit Gem Pack numbers:
    /// the card it names is among the read cards though the picture search ranks it below the best three.
    @Test(.enabled(if: featurePrintAvailable, "Vision's feature print is unavailable on this machine"))
    func everyReadNumberIsLookedUpRegularNumbersToo() throws {
        let s = try rankedFourth(7, number: "4/165", text: ["掷1次硬币若为正面则从牌库抽出"], fourthPrinted: "4/165", art: 0.85, full: 0.95)
        let result = try s.recognizer.recognize(frame: s.frame)
        // The picture search ranks the card fourth, behind the three with the very picture.
        #expect(result.candidates.prefix(3).map(\.card) == s.decoys)
        #expect(!result.candidates.prefix(3).contains { $0.card == s.fourth })
        // But the number read on it names it, and the lookup puts it among the read cards.
        #expect(result.readCards.map(\.card) == [s.fourth])
        #expect(result.confirmed == nil)
    }

    /// The confirms mark: a looked-up regular number never confirms a card, while a number read with four
    /// digits before the line (a Gem Pack number) may.
    @Test(.enabled(if: featurePrintAvailable, "Vision's feature print is unavailable on this machine"))
    func aLookedUpRegularNumberNeverConfirmsButAFourDigitOneMay() throws {
        // Regular number, looked up, within reach of the best match: among the read cards, but no confirm.
        let regular = try rankedFourth(7, number: "4/165", text: ["掷1次硬币若为正面则从牌库抽出"], fourthPrinted: "4/165", art: 0.85, full: 0.95)
        let r1 = try regular.recognizer.recognize(frame: regular.frame)
        #expect(r1.readCards.map(\.card) == [regular.fourth])
        #expect(r1.confirmed == nil)
        // Four digits before the line, "0104/09" read as "104/9" and "104": the lookup may confirm.
        let gemPack = try rankedFourth(8, number: "0104/09", text: ["掷1次硬币若为正面则从牌库抽出"], fourthPrinted: "104", official: 0, art: 0.85, full: 0.95)
        let r2 = try gemPack.recognizer.recognize(frame: gemPack.frame)
        #expect(r2.printed.contains("104"))
        #expect(r2.confirmed == gemPack.fourth)
    }

    /// The numbers read with four digits before the line are reported as Gem Pack numbers.
    @Test(.enabled(if: featurePrintAvailable, "Vision's feature print is unavailable on this machine"))
    func gemPackPrintedHoldsTheNumbersReadWithFourDigitsBeforeTheLine() throws {
        let maker = CardRecognizer()
        let d = try drawn(drawCard(8, number: "0104/09"), maker)
        let c = card("t", "zh-cn", "104", official: 0)
        let index = try CardIndex(cards: [c], values: d.art + d.full, dim: d.dim)
        let recognizer = CardRecognizer(index: index)
        recognizer.warmUp()
        let result = try recognizer.recognize(frame: d.frame)
        #expect(result.printed.contains("104/9") && result.printed.contains("104"))
        #expect(result.gemPackPrinted.contains("104/9") && result.gemPackPrinted.contains("104"))
    }

    /// The twin lookup is passed to settle and takes the most alike twin, not the first: of two cards in the
    /// other kind of Chinese with the same printed number, the one nearer the frame blocks the number and is
    /// among the choices, the further one is nowhere.
    @Test(.enabled(if: featurePrintAvailable, "Vision's feature print is unavailable on this machine"))
    func theTwinLookupTakesTheMostAlikeTwin() throws {
        let maker = CardRecognizer()
        let d = try drawn(drawCard(9, number: "7/165"), maker)
        // On top a card whose number is not read; then the card whose number is read, not among the best
        // picture matches either; then two twins in the other kind of Chinese, the further one first in the
        // index, so that taking the first twin instead of the most alike one is visible.
        let top = card("d", "zh-tw", "8/165"), read = card("a", "zh-tw", "7/165")
        let far = card("t2", "zh-cn", "7/165"), near = card("t1", "zh-cn", "7/165")
        let aArt = blend(d.art, 0.88, noise(d.dim, seed: 31)), aFull = blend(d.full, 0.82, noise(d.dim, seed: 32))
        let nArt = blend(d.art, 0.80, noise(d.dim, seed: 33)), nFull = blend(d.full, 0.76, noise(d.dim, seed: 34))
        let fArt = blend(d.art, 0.55, noise(d.dim, seed: 35)), fFull = blend(d.full, 0.45, noise(d.dim, seed: 36))
        var values: [Float] = d.art + d.full  // the top card has the very picture
        values += aArt + aFull + fArt + fFull + nArt + nFull
        let index = try CardIndex(cards: [top, read, far, near], values: values, dim: d.dim)
        let recognizer = CardRecognizer(index: index)
        recognizer.warmUp()
        let result = try recognizer.recognize(frame: d.frame)
        #expect(result.confirmed == nil)
        #expect(result.severalLanguages)
        #expect(result.candidates.map(\.card) == [read])
        #expect(result.sharing.contains(near))
        #expect(!result.sharing.contains(far))
    }

    /// The number lookup and the twin lookup leave out the cards in `without`.
    @Test(.enabled(if: featurePrintAvailable, "Vision's feature print is unavailable on this machine"))
    func theNumberAndTwinLookupsRespectTheWithoutSet() throws {
        // The number lookup: without the card the read number names, it is not among the read cards.
        let regular = try rankedFourth(7, number: "4/165", text: ["掷1次硬币若为正面则从牌库抽出"], fourthPrinted: "4/165", art: 0.85, full: 0.95)
        let whole = try regular.recognizer.recognize(frame: regular.frame)
        #expect(whole.readCards.map(\.card) == [regular.fourth])
        let without = try regular.recognizer.recognize(frame: regular.frame, without: [regular.fourth.id])
        #expect(!without.readCards.contains { $0.card == regular.fourth })
        #expect(without.confirmed == nil)
        // The twin lookup: without the nearer twin, the further one is the twin, and the nearer one is nowhere.
        let maker = CardRecognizer()
        let d = try drawn(drawCard(9, number: "7/165"), maker)
        let top = card("d", "zh-tw", "8/165"), read = card("a", "zh-tw", "7/165")
        let far = card("t2", "zh-cn", "7/165"), near = card("t1", "zh-cn", "7/165")
        let aArt = blend(d.art, 0.88, noise(d.dim, seed: 31)), aFull = blend(d.full, 0.82, noise(d.dim, seed: 32))
        let nArt = blend(d.art, 0.80, noise(d.dim, seed: 33)), nFull = blend(d.full, 0.76, noise(d.dim, seed: 34))
        let fArt = blend(d.art, 0.55, noise(d.dim, seed: 35)), fFull = blend(d.full, 0.45, noise(d.dim, seed: 36))
        var values: [Float] = d.art + d.full
        values += aArt + aFull + fArt + fFull + nArt + nFull
        let index = try CardIndex(cards: [top, read, far, near], values: values, dim: d.dim)
        let recognizer = CardRecognizer(index: index)
        recognizer.warmUp()
        let baseline = try recognizer.recognize(frame: d.frame)
        #expect(baseline.sharing.contains(near))
        let leftOut = try recognizer.recognize(frame: d.frame, without: [near.id])
        #expect(!leftOut.sharing.contains(near))
        #expect(leftOut.sharing.contains(far))
        #expect(leftOut.confirmed == nil)
    }

    /// A looked-up card more than `lookedUpBehind` (0.20) behind the best match is not used: the read number
    /// is another card's. Within the limit it is used.
    @Test(.enabled(if: featurePrintAvailable, "Vision's feature print is unavailable on this machine"))
    func aLookedUpCardMoreThan20BehindTheBestIsNotUsed() throws {
        let maker = CardRecognizer()
        let d = try drawn(drawCard(10, number: "4/165", text: ["掷1次硬币若为正面则从牌库抽出"]), maker)
        let decoys = [card("d1", "zh-cn", "1/165"), card("d2", "zh-cn", "2/165"), card("d3", "zh-cn", "3/165")]
        // Two cards print the read number: one within 0.20 of the best match, one further behind.
        let near = card("n", "zh-cn", "4/165"), far = card("f", "zh-cn", "4/165")
        let nArt = blend(d.art, 0.88, noise(d.dim, seed: 41)), nFull = blend(d.full, 0.82, noise(d.dim, seed: 42))
        let fArt = blend(d.art, 0.78, noise(d.dim, seed: 43)), fFull = blend(d.full, 0.72, noise(d.dim, seed: 44))
        var values: [Float] = []
        for _ in decoys { values += d.art + d.full }
        values += nArt + nFull + fArt + fFull
        let index = try CardIndex(cards: decoys + [near, far], values: values, dim: d.dim)
        let recognizer = CardRecognizer(index: index)
        recognizer.warmUp()
        let result = try recognizer.recognize(frame: d.frame)
        #expect(result.readCards.map(\.card) == [near])
        #expect(!result.readCards.contains { $0.card == far })
        #expect(result.confirmed == nil)
    }
}
