// Draws the invented cards of scripts/try_server.py --scan, enough like cards that the scanner can tell them apart and read them.
//   swift scripts/try_pictures.swift <cards.json>
import CoreText
import Foundation
import ImageIO

struct Card: Decodable {
    let file, language, name, number: String
    let art: UInt64
    let lines: [String]
}

/// The same numbers for the same artwork.
struct Random: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

let width = 600.0, height = 838.0
let fonts = ["ja": "HiraginoSans-W4", "zh-tw": "PingFangTC-Regular", "zh-cn": "PingFangSC-Regular"]
let black = CGColor(gray: 0, alpha: 1), white = CGColor(gray: 1, alpha: 1)

func draw(_ card: Card) {
    var random = Random(state: card.art)
    func number(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &random) }
    func colour(_ saturation: ClosedRange<Double>, _ brightness: ClosedRange<Double>) -> CGColor {
        // Hue, saturation and brightness to red, green and blue.
        let h = number(0...6), s = number(saturation), v = number(brightness)
        let part = { (n: Double) in v - v * s * max(0, min(1, min((n + h).truncatingRemainder(dividingBy: 6), 4 - (n + h).truncatingRemainder(dividingBy: 6)))) }
        return CGColor(red: part(5), green: part(3), blue: part(1), alpha: 1)
    }
    let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Places are from the bottom left corner.
    func fill(_ colour: CGColor, _ rect: CGRect) {
        context.setFillColor(colour)
        context.fill(rect)
    }
    func write(_ text: String, size: Double, x: Double, y: Double) {
        let font = CTFontCreateWithName((fonts[card.language] ?? "Helvetica") as CFString, size, nil)
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: black] as CFDictionary
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes)!), context)
    }

    fill(colour(0.2...0.6, 0.6...0.95), CGRect(x: 0, y: 0, width: width, height: height))
    let body = CGRect(x: 24, y: 24, width: width - 48, height: height - 48)
    fill(colour(0.05...0.15, 0.93...1), body)

    let art = CGRect(x: 42, y: height * 0.52, width: width - 84, height: height * 0.37)
    context.saveGState()
    context.clip(to: art)
    fill(colour(0.3...1, 0.3...1), art)
    for _ in 0..<14 {
        context.setFillColor(colour(0.4...1, 0.2...1))
        let size = number(40...260), x = number(art.minX...art.maxX), y = number(art.minY...art.maxY)
        switch Int(number(0...2.999)) {
        case 0: context.fillEllipse(in: CGRect(x: x - size / 2, y: y - size / 3, width: size, height: size * number(0.4...1)))
        case 1: context.fill(CGRect(x: x - size / 2, y: y - size / 4, width: size, height: size * number(0.2...0.8)))
        default:
            context.move(to: CGPoint(x: x, y: y + size / 2))
            context.addLine(to: CGPoint(x: x - size * number(0.2...0.7), y: y - size / 2))
            context.addLine(to: CGPoint(x: x + size * number(0.2...0.7), y: y - size / 3))
            context.fillPath()
        }
    }
    context.restoreGState()

    write(card.name, size: 36, x: 44, y: height - 72)
    for (line, text) in card.lines.enumerated() { write(text, size: 30, x: 50, y: height * (0.42 - 0.07 * Double(line))) }

    // The number, about 3.5% of the card's height, on white in the bottom left corner.
    fill(white, CGRect(x: 30, y: 24, width: 200, height: 46))
    write(card.number, size: height * 0.035, x: 40, y: 36)

    let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: card.file) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Couldn't write \(card.file)") }
}

let cards = try JSONDecoder().decode([Card].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
DispatchQueue.concurrentPerform(iterations: cards.count) { draw(cards[$0]) }
