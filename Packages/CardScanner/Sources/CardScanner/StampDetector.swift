import CoreGraphics

/// Looks for the anniversary stamp on a straightened card: a flat yellow mouse head with two black-tipped ears and a red
/// digit on each cheek. Reprints carry it, with the artwork and the number of the original.
///
/// A hit says that the card is stamped. No hit says nothing: glare or a finger can hide the stamp, and on cards that are
/// printed sideways it is somewhere else.
enum StampDetector {
    /// The card is looked at in this size.
    private static let width = 360, height = 503

    private static let yellow: UInt8 = 1, red: UInt8 = 2, dark: UInt8 = 4

    // Places on the stamp, from the middle of the head, in card widths at scale 1. All must be yellow, but one.
    private static let head: [(x: Double, y: Double)] = [
        (0, 0), (0, -0.033), (0, 0.033), (0, -0.046), (0, 0.047), (-0.028, -0.028), (0.028, -0.028), (-0.025, 0.035),
        (0.025, 0.035), (-0.022, 0), (0.022, 0), (-0.058, -0.050), (0.064, -0.050),
    ]
    // Around the stamp: between the ears, beside and below the head. A yellow card or picture goes on there.
    private static let around: [(x: Double, y: Double)] = [
        (0, -0.085), (-0.095, 0.010), (0.095, 0.010), (-0.072, 0.062), (0.072, 0.062), (0, 0.078),
    ]
    // The black tips of the ears and the red digits.
    private static let ears: [(x: Double, y: Double)] = [(-0.096, -0.090), (0.097, -0.092)]
    private static let cheeks: [(x: Double, y: Double)] = [(-0.052, 0.016), (0.055, 0.016)]
    /// Cards are not always cropped exactly, so the stamp is looked for in several sizes.
    private static let scales: [Double] = [0.76, 0.84, 0.92, 1, 1.08]
    // Where the middle of the head can be: the right side of the card, and mirrored on the left.
    private static let across = 0.68...0.92, down = 0.36...0.66
    /// How much the yellows of the head may differ, as green per red in 200ths: the stamp is one flat colour.
    private static let flat = 14

    static func find(in card: CGImage) -> Bool {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(card, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        var colors = [UInt8](repeating: 0, count: width * height), tones = colors
        for i in colors.indices {
            let r = Int(pixels[i * 4]), g = Int(pixels[i * 4 + 1]), b = Int(pixels[i * 4 + 2])
            // Hardly any blue: the yellow of electric cards and of old borders has more.
            if r > 180 && g * 100 > r * 68 && g * 100 < r * 108 && b * 100 < r * 14 {
                colors[i] = yellow
                tones[i] = UInt8(g * 200 / r)
            } else if r > 120 && g * 2 < r && b * 5 < r * 3 {
                colors[i] = red
            } else if max(r, g, b) < 100 {
                colors[i] = dark
            }
        }
        return find(colors: colors, tones: tones)
    }

    /// One value per pixel, top row first.
    private static func find(colors: [UInt8], tones: [UInt8]) -> Bool {
        let w = Double(width)
        /// The share of a square of side `2 * half + 1` that has the colour.
        func share(_ color: UInt8, _ x: Int, _ y: Int, _ half: Int) -> Double {
            guard x >= half, y >= half, x < width - half, y < height - half else { return 0 }
            var n = 0
            for row in y - half...y + half {
                for column in x - half...x + half where colors[row * width + column] == color { n += 1 }
            }
            return Double(n) / Double((2 * half + 1) * (2 * half + 1))
        }
        for scale in scales {
            func pixels(_ places: [(x: Double, y: Double)]) -> [(x: Int, y: Int)] {
                places.map { (Int(($0.x * scale * w).rounded()), Int(($0.y * scale * w).rounded())) }
            }
            let head = pixels(head), around = pixels(around), ears = pixels(ears), cheeks = pixels(cheeks)
            let half = Int((0.02 * scale * w).rounded())
            for side in [across, (1 - across.upperBound)...(1 - across.lowerBound)] {
                for cy in stride(from: Int(down.lowerBound * Double(height)), through: Int(down.upperBound * Double(height)), by: 2) {
                    positions: for cx in stride(from: Int(side.lowerBound * w), through: Int(side.upperBound * w), by: 2) {
                        // The head first: nearly every position fails here, on the first pixels.
                        var misses = 0, low = 255, high = 0
                        for p in head {
                            let x = cx + p.x, y = cy + p.y
                            if x >= 0, x < width, y >= 0, y < height, colors[y * width + x] == yellow {
                                low = min(low, Int(tones[y * width + x]))
                                high = max(high, Int(tones[y * width + x]))
                            } else {
                                misses += 1
                                if misses > 1 { continue positions }
                            }
                        }
                        guard high - low <= flat,
                              around.count(where: { share(yellow, cx + $0.x, cy + $0.y, 1) > 0.5 }) <= 1,
                              // Ear tips: much black, give or take where they are.
                              ears.allSatisfy({ ear in
                                  [(0, 0), (-4, 0), (4, 0), (0, -4), (0, 4)].contains { share(dark, cx + ear.x + $0.0, cy + ear.y + $0.1, 3) >= 0.45 }
                              }),
                              // Digits: some red among the yellow, never a red field.
                              cheeks.allSatisfy({ cheek in
                                  let r = share(red, cx + cheek.x, cy + cheek.y, half)
                                  return r >= 0.07 && r <= 0.8 && share(yellow, cx + cheek.x, cy + cheek.y, half + 3) >= 0.2
                              })
                        else { continue }
                        return true
                    }
                }
            }
        }
        return false
    }
}
