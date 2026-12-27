import CoreImage
import Foundation
import Vision

/// What one camera frame showed.
public struct FrameResult: Sendable {
    /// Best artwork matches first.
    public var candidates: [Candidate]
    /// Numbers read in the bottom corners.
    public var printed: [String]
    /// The card whose printed number was read and whose artwork also looks right.
    public var confirmed: Card?
    /// Cards with the same artwork as the confirmed card, or else the best match.
    public var sharing: [Card] = []
    /// The anniversary stamp was seen. Only looked for when that decides between cards with the same artwork or number.
    public var stamped = false
    public var usedEdges = false
    public var edgesMs = 0.0, artMs = 0.0, numberMs = 0.0

    public var totalMs: Double { edgesMs + artMs + numberMs }
    public var margin: Float { candidates.count > 1 ? candidates[0].similarity - candidates[1].similarity : 0 }

    public init(candidates: [Candidate] = [], printed: [String] = [], confirmed: Card? = nil) {
        self.candidates = candidates
        self.printed = printed
        self.confirmed = confirmed
    }
}

/// Recognises the card in a frame. Calls block for tens of milliseconds: use from one background queue.
public final class CardRecognizer: Sendable {
    public let index: CardIndex?
    private let context = CIContext(options: [.cacheIntermediates: false])

    public init(index: CardIndex) { self.index = index }
    /// Without an index: fingerprints only.
    package init() { index = nil }

    /// The first use of each Vision model is slow: call this while the camera starts.
    public func warmUp() {
        _ = try? recognize(frame: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1920)))
    }

    // MARK: Frame -> card

    /// - Parameter guide: where the card is expected, in frame pixels from the bottom-left.
    public func recognize(frame: CIImage, guide: CGRect? = nil, readNumber: Bool = true) throws -> FrameResult {
        try recognize(frame: frame, guide: guide, readNumber: readNumber, without: [])
    }

    /// - Parameter without: card ids to leave out, to see what happens to a card that isn't in the data.
    package func recognize(frame: CIImage, guide: CGRect? = nil, readNumber: Bool = true, without: Set<String>) throws -> FrameResult {
        guard let index else { return FrameResult() }
        var result = FrameResult()
        let guide = guide ?? CardGeometry.guide(in: frame.extent.size)

        var t = Self.now()
        var crops = [render(frame.cropped(to: guide))]
        if let quad = try findCard(in: frame, near: guide) { crops.append(render(straighten(frame, quad))) }
        result.edgesMs = Self.now() - t

        t = Self.now()
        var best = crops[0]
        for (i, crop) in crops.enumerated() {
            let p = try fingerprints(crop)
            let found = index.search(art: p.art, full: p.full).filter { !without.contains($0.card.id) }
            if i == 0 || found.first?.similarity ?? -1 > result.candidates.first?.similarity ?? -1 {
                result.candidates = found
                result.usedEdges = i > 0
                best = crop
            }
        }
        result.artMs = Self.now() - t

        if readNumber {
            t = Self.now()
            // The corner where the best match has its number. The other one only when that didn't settle it.
            var corners = [CardGeometry.numberLeft, CardGeometry.numberRight]
            if result.candidates.first?.card.numberOnRight == true { corners.reverse() }
            result.printed = try readNumbers(best, in: corners[0])
            result.confirmed = Self.confirm(result)
            if result.confirmed == nil {
                result.printed += try readNumbers(best, in: corners[1]).filter { !result.printed.contains($0) }
                result.confirmed = Self.confirm(result)
            }
            result.numberMs = Self.now() - t

            t = Self.now()
            if let top = result.candidates.first, top.similarity >= ScanTracker.presentSimilarity || result.confirmed != nil {
                func sharing(_ card: Card) -> [Card] { index.sharingArtwork(card).filter { !without.contains($0.id) } }
                result.sharing = sharing(top.card)
                if result.confirmed == nil { result.confirmed = Self.confirm(result) }
                if let card = result.confirmed, card.id != top.card.id { result.sharing = sharing(card) }
            }
            // The straightened outline when there is one: there the stamp is where it should be.
            let alike = result.sharing + [result.candidates.first?.card, result.confirmed].compactMap { $0 }
            if alike.contains(where: \.stamped), !alike.allSatisfy(\.stamped) { result.stamped = StampDetector.find(in: crops[crops.count - 1]) }
            result.artMs += Self.now() - t
        }
        return result
    }

    /// The card whose number was read, if its artwork is not too far behind the best match, or the same as the best match's.
    static func confirm(_ r: FrameResult) -> Card? {
        guard let top = r.candidates.first else { return nil }
        // The reader can lose a first digit: "14/130" read on "114/130" is not the card numbered 14.
        let numbers = r.printed.filter { n in top.card.printed.map { $0.count > n.count && $0.hasSuffix(n) } != true }
        func read(_ card: Card) -> Bool { card.printed.map(numbers.contains) == true }
        return r.candidates.first { $0.similarity > top.similarity - 0.2 && read($0.card) }?.card ?? r.sharing.first(where: read)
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

    private func readNumbers(_ card: CGImage, in corner: CGRect) throws -> [String] {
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
