import CardScanner
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

struct RNG: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// A 1080x1920 "camera frame": the card roughly in the guide, tilted, blurred, unevenly lit, with glare and noise.
/// `shake` varies the same shot slightly, like consecutive frames from a hand-held phone.
func syntheticFrame(_ ref: String, seed: UInt64, shake: UInt64? = nil) throws -> CIImage {
    var g = RNG(s: seed), h2 = RNG(s: seed &* 7919 &+ (shake ?? 0))
    func r(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let v = CGFloat.random(in: a...b, using: &g)
        guard shake != nil else { return v }
        return min(b, max(a, v + CGFloat.random(in: -0.15...0.15, using: &h2) * (b - a)))
    }
    let size = CGSize(width: 1080, height: 1920), full = CGRect(origin: .zero, size: size)
    let guide = CardGeometry.guide(in: size)
    let card = try referenceImage(ref)
    let scale = r(0.88, 1.06), dx = r(-0.04, 0.04) * guide.width, dy = r(-0.04, 0.04) * guide.height, angle = r(-0.09, 0.09)
    let w = guide.width * scale / 2, h = guide.height * scale / 2
    func corner(_ x: CGFloat, _ y: CGFloat) -> CIVector {
        let px = x * w * (1 + r(-0.025, 0.025)), py = y * h * (1 + r(-0.025, 0.025))
        return CIVector(x: guide.midX + dx + px * cos(angle) - py * sin(angle), y: guide.midY + dy + px * sin(angle) + py * cos(angle))
    }
    var img = card.applyingFilter("CIPerspectiveTransform", parameters: [
        "inputTopLeft": corner(-1, 1), "inputTopRight": corner(1, 1),
        "inputBottomLeft": corner(-1, -1), "inputBottomRight": corner(1, -1),
    ])
    let bg = CIImage(color: CIColor(red: r(0.1, 0.9), green: r(0.1, 0.9), blue: r(0.1, 0.9)))
    img = img.composited(over: bg).cropped(to: full)
    let glare = CIFilter.radialGradient()
    glare.center = CGPoint(x: guide.minX + r(0, 1) * guide.width, y: guide.minY + r(0, 1) * guide.height)
    glare.radius0 = Float(r(10, 60)); glare.radius1 = Float(r(150, 420))
    glare.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: r(0.3, 0.9)); glare.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
    img = glare.outputImage!.composited(over: img).cropped(to: full)
    img = img.applyingFilter("CIColorControls", parameters: ["inputBrightness": r(-0.15, 0.1), "inputContrast": r(0.75, 1.1), "inputSaturation": r(0.7, 1.15)])
        .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: r(5000, 8000), y: 0)])
    img = img.clampedToExtent().applyingGaussianBlur(sigma: Double(r(0.3, 2.0))).cropped(to: full)
    let noise = CIFilter.randomGenerator().outputImage!.cropped(to: full)
        .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0])
        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.06)])
    return noise.composited(over: img).cropped(to: full)
}
