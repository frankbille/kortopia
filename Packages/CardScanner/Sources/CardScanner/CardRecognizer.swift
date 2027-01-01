import CoreImage
import Foundation
import Vision

/// What one camera frame showed.
public struct FrameResult: Sendable {
    /// Best artwork matches first. Of one language, or of those the card can still be in.
    public var candidates: [Candidate]
    /// Numbers read in the bottom corners.
    public var printed: [String]
    /// The numbers read with four digits before the line, as Gem Packs print them.
    public var gemPackPrinted: [String] = []
    /// The card whose printed number was read and whose artwork also looks right.
    public var confirmed: Card?
    /// Cards whose printed number was read, with their own similarity to the frame, whatever rank the picture
    /// search gave them: among the near matches, or looked up by number. Only a language that fits the script
    /// that was read, if one was read. Being too far behind to confirm gates accepting them, not asking about
    /// them; a looked-up regular number never confirms by itself.
    public var readCards: [Candidate] = []
    /// Cards with the same artwork as the confirmed card, or else the best match.
    public var sharing: [Card] = []
    /// The anniversary stamp was seen. Only looked for when that decides between cards with the same artwork or number.
    public var stamped = false
    /// What the text on the card is written with. Nil: it couldn't be read, or nothing depends on it.
    public var script: CardScript?
    /// The card is printed in several languages, and this frame doesn't say which of them it is.
    public var severalLanguages = false
    /// Cards in other languages that look the same. They are ruled out, or are among the candidates.
    public var otherLanguages: [Card] = []
    /// It is written with something that no card like it is: `script` says what.
    public var foreign = false
    /// A card in a language that is ruled out looks much more like it than the candidates, so what they look like says nothing.
    public var outdone = false
    /// Cards in other languages with the very same picture, when the card itself isn't there: it is `foreign`, or has `otherNumber`.
    public var samePicture: [Candidate] = []
    /// A number that none of `samePicture` has, when the text can't be read.
    public var otherNumber: String?
    public var usedEdges = false
    public var edgesMs = 0.0, artMs = 0.0, numberMs = 0.0, scriptMs = 0.0

    public var totalMs: Double { edgesMs + artMs + numberMs + scriptMs }
    public var margin: Float { candidates.count > 1 ? candidates[0].similarity - candidates[1].similarity : 0 }

    public init(candidates: [Candidate] = [], printed: [String] = [], confirmed: Card? = nil) {
        self.candidates = candidates
        self.printed = printed
        self.confirmed = confirmed
    }
}

/// Recognises the card in a frame. Calls block for tens of milliseconds: use from one background queue.
public final class CardRecognizer: Sendable {
    /// The name of how `fingerprints` makes them, which the server knows them by. Another way needs another name.
    public static let method = "vision2-crop1"
    public let index: CardIndex?
    private let context: CIContext

    /// Without an index it recognises nothing yet, but can be warmed up.
    public convenience init(index: CardIndex? = nil) { self.init(index, CIContext(options: [.cacheIntermediates: false])) }

    private init(_ index: CardIndex?, _ context: CIContext) { (self.index, self.context) = (index, context) }

    /// The same with other cards, ready at once.
    public func with(_ index: CardIndex) -> CardRecognizer { CardRecognizer(index, context) }

    /// The first use of each Vision model is slow: call this while the camera starts.
    public func warmUp() {
        let frame = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1920)), guide = CardGeometry.guide(in: frame.extent.size)
        let card = render(frame.cropped(to: guide))
        _ = try? findCard(in: frame, near: guide)
        _ = try? fingerprints(card)
        _ = try? readNumbers(card, in: CardGeometry.numberLeft)
        _ = try? readScript(card)
    }

    // MARK: Frame -> card

    /// - Parameters:
    ///   - guide: where the card is expected, in frame pixels from the bottom-left.
    ///   - script: `ScanTracker.script`, so that it isn't read again on every frame.
    public func recognize(frame: CIImage, guide: CGRect? = nil, readNumber: Bool = true, script: CardScript? = nil) throws -> FrameResult {
        try recognize(frame: frame, guide: guide, readNumber: readNumber, script: script, without: [])
    }

    /// - Parameter without: card ids to leave out, to see what happens to a card that isn't in the data.
    package func recognize(frame: CIImage, guide: CGRect? = nil, readNumber: Bool = true, script: CardScript? = nil, without: Set<String>) throws -> FrameResult {
        guard let index else { return FrameResult() }
        var result = FrameResult()
        let guide = guide ?? CardGeometry.guide(in: frame.extent.size)

        var t = Self.now()
        var crops = [render(frame.cropped(to: guide))]
        if let quad = try findCard(in: frame, near: guide) { crops.append(render(straighten(frame, quad))) }
        result.edgesMs = Self.now() - t

        t = Self.now()
        // The best crop in each language: which one that is must not depend on what the others have.
        var found: [(list: [Candidate], crop: Int)] = []
        var prints: [(art: [Float], full: [Float])] = []
        for (i, crop) in crops.enumerated() {
            let p = try fingerprints(crop)
            prints.append(p)
            for (language, all) in index.search(art: p.art, full: p.full).enumerated() {
                let list = all.filter { !without.contains($0.card.id) }
                if i == 0 { found.append((list, 0)) } else if list.first?.similarity ?? -1 > found[language].list.first?.similarity ?? -1 { found[language] = (list, i) }
            }
        }
        var languages = Languages(found.map(\.list))
        guard let best = found.max(by: { $0.list.first?.similarity ?? -1 < $1.list.first?.similarity ?? -1 }), let top = languages.top else { return result }
        result.usedEdges = best.crop > 0
        result.candidates = best.list
        result.artMs = Self.now() - t
        guard readNumber else { return result }

        t = Self.now()
        // The corner where the best match has its number. The other one, and the other crop, only when that didn't settle it.
        var corners = [CardGeometry.numberLeft, CardGeometry.numberRight]
        if top.card.numberOnRight { corners.reverse() }
        let near = Set(found.filter { $0.list.first?.similarity ?? -1 > top.similarity - 2 * ScanTracker.minMargin }.map(\.crop))
        var gemPackRead: [String] = []
        for crop in [best.crop] + near.subtracting([best.crop]) {
            for corner in corners where languages.confirmed.isEmpty {
                let more = try readNumbers(crops[crop], in: corner)
                languages.printed += more.all.filter { !languages.printed.contains($0) }
                gemPackRead += more.gemPack.filter { !gemPackRead.contains($0) }
            }
        }
        languages.gemPackPrinted = gemPackRead
        result.numberMs = Self.now() - t

        t = Self.now()
        func sharing(_ card: Card) -> [Card] { index.sharingArtwork(card).filter { !without.contains($0.id) } }
        if top.similarity >= ScanTracker.presentSimilarity || !languages.confirmed.isEmpty { languages.sharing = sharing(top.card) }
        result.artMs += Self.now() - t
        if languages.needsScript {
            t = Self.now()
            languages.script = try script ?? readScript(crops[best.crop])
            result.scriptMs = Self.now() - t
        }
        t = Self.now()
        // Every read number is looked up, so that a card ranked below the three best can still be shown among the
        // choices when no card is confirmed. Only the numbers with four digits before the line (Gem Packs) may
        // confirm a card; a looked-up regular number is for the choices only.
        for number in languages.printed {
            for card in index.cardsPrinted(number) where !without.contains(card.id) {
                guard let similarity = index.similarity(of: card, art: prints[best.crop].art, full: prints[best.crop].full) else { continue }
                let candidate = Candidate(card: card, similarity: similarity)
                languages.lookedUp.append(candidate)
                if gemPackRead.contains(number) { languages.byNumber.append(candidate) }
            }
        }
        func twin(_ card: Card) -> (Card, Float)? {
            // All cards in the other kind of Chinese with the same printed number; the most alike one to the frame decides.
            var mostAlike: (Card, Float)? = nil
            for twinCard in index.chineseTwins(of: card) where !without.contains(twinCard.id) {
                guard let sim = index.similarity(of: twinCard, art: prints[best.crop].art, full: prints[best.crop].full) else { continue }
                if mostAlike == nil || sim > mostAlike!.1 { mostAlike = (twinCard, sim) }
            }
            return mostAlike
        }
        func likeness(_ card: Card) -> Float? { index.similarity(of: card, art: prints[best.crop].art, full: prints[best.crop].full) }
        languages.settle(into: &result, sharing: sharing, twin: twin, likeness: likeness)
        result.artMs += Self.now() - t
        // Nothing waits for this: the name is only read when the card isn't there.
        var nameMs = 0.0
        try languages.findPicture(into: &result, setSizes: index.setSizes, sharing: sharing) {
            let began = Self.now()
            defer { nameMs = Self.now() - began }
            return try readNames(crops[best.crop])
        }
        result.scriptMs += nameMs
        t = Self.now()
        // The straightened outline when there is one: there the stamp is where it should be.
        let alike = result.sharing + [result.candidates.first?.card, result.confirmed].compactMap { $0 }
        if alike.contains(where: \.stamped), !alike.allSatisfy(\.stamped) { result.stamped = StampDetector.find(in: crops[crops.count - 1]) }
        result.artMs += Self.now() - t
        return result
    }


    // MARK: Steps

    package func fingerprints(_ card: CGImage) throws -> (art: [Float], full: [Float]) {
        let requests = [CardGeometry.art, CardGeometry.full].map { region in
            let r = VNGenerateImageFeaturePrintRequest()
            r.revision = CardGeometry.visionRevision
            r.imageCropAndScaleOption = .scaleFill
            r.regionOfInterest = region
            return r
        }
        try VNImageRequestHandler(cgImage: card).perform(requests)
        let v = try requests.map { r -> [Float] in
            guard let o = r.results?.first, o.elementType == .float else { throw CocoaError(.featureUnsupported) }
            var f = o.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let norm = sqrt(f.reduce(0) { $0 + $1 * $1 })
            for i in f.indices { f[i] /= norm }
            return f
        }
        return (v[0], v[1])
    }

    private func readNumbers(_ card: CGImage, in corner: CGRect) throws -> CardNumberParser.Read {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = false
        r.recognitionLanguages = ["en-US"]
        r.regionOfInterest = corner
        try VNImageRequestHandler(cgImage: card).perform([r])
        return CardNumberParser.numbers(in: (r.results ?? []).map {
            CardNumberParser.Line(strings: $0.topCandidates(3).map(\.string), box: $0.boundingBox)
        })
    }

    private func readScript(_ card: CGImage) throws -> CardScript? {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = false
        r.recognitionLanguages = ["ja-JP", "zh-Hant", "zh-Hans", "en-US"]
        r.regionOfInterest = CardGeometry.text
        try VNImageRequestHandler(cgImage: card).perform([r])
        return CardScript(of: (r.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }

    /// What is written at the top of the card, among it the name.
    private func readNames(_ card: CGImage) throws -> [String] {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = false
        r.recognitionLanguages = ["zh-Hans", "zh-Hant", "ja-JP", "en-US"]
        r.regionOfInterest = CardGeometry.name
        try VNImageRequestHandler(cgImage: card).perform([r])
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }

    private func findCard(in frame: CIImage, near guide: CGRect) throws -> VNRectangleObservation? {
        let r = VNDetectRectanglesRequest()
        r.minimumAspectRatio = 0.6
        r.maximumAspectRatio = 0.85
        r.minimumSize = 0.4
        r.quadratureTolerance = 20
        r.minimumConfidence = 0.5
        r.maximumObservations = 6
        let scaled = frame.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        guard let small = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        try VNImageRequestHandler(cgImage: small).perform([r])
        let size = frame.extent.size
        func overlap(_ o: VNRectangleObservation) -> CGFloat {
            let b = VNImageRectForNormalizedRect(o.boundingBox, Int(size.width), Int(size.height))
            let i = b.intersection(guide), inter = i.isNull ? 0 : i.width * i.height
            return inter / (b.width * b.height + guide.width * guide.height - inter)
        }
        return (r.results ?? []).filter { overlap($0) > 0.6 }.max { overlap($0) < overlap($1) }
    }

    private func straighten(_ frame: CIImage, _ q: VNRectangleObservation) -> CIImage {
        let s = frame.extent.size
        func v(_ p: CGPoint) -> CIVector { CIVector(x: p.x * s.width, y: p.y * s.height) }
        return frame.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": v(q.topLeft), "inputTopRight": v(q.topRight),
            "inputBottomLeft": v(q.bottomLeft), "inputBottomRight": v(q.bottomRight),
        ])
    }

    /// Scales any card-shaped image to the working size.
    package func render(_ image: CIImage) -> CGImage {
        let e = image.extent, size = CardGeometry.size
        let scaled = image
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: size.width / e.width, y: size.height / e.height))
            .composited(over: CIImage(color: .gray))
        return context.createCGImage(scaled, from: CGRect(origin: .zero, size: size))!
    }

    /// A frame as JPEG, for logging.
    public func jpeg(_ image: CIImage) -> Data? {
        context.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    /// Monotonic milliseconds, the clock `ScanTracker.feed` expects.
    public static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
}
