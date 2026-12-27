#!/usr/bin/env swift
// Renders the app icon (light, dark, tinted) into the asset catalog. Run on macOS:
//   swift scripts/make_icon.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024.0
let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1] : "App/Resources/Assets.xcassets/AppIcon.appiconset")
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, alpha])!
}

struct Palette {
    var top, bottom, leftCard, rightCard, card, skyTop, skyBottom, sun, farHill, nearHill: UInt32
    var shadow: CGFloat
}

func gradient(_ ctx: CGContext, _ a: UInt32, _ b: UInt32, in rect: CGRect) {
    let g = CGGradient(colorsSpace: space, colors: [rgb(a), rgb(b)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> CGRect {
    CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
}

/// Three trading cards fanned out. On the front one the sun rises over soft hills: a perfect place for your cards.
func render(_ palette: Palette, to name: String) {
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let full = CGRect(x: 0, y: 0, width: size, height: size)
    gradient(ctx, palette.top, palette.bottom, in: full)

    // Soft light pool behind the motif.
    let glow = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.16), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 560), startRadius: 0, endCenter: CGPoint(x: 512, y: 560), endRadius: 560, options: [])

    let card = CGRect(x: 282, y: 186, width: 460, height: 642)
    ctx.translateBy(x: 0, y: 22)

    /// A card turned around a point near its foot, as when held in a hand.
    func draw(_ color: UInt32, angle: CGFloat, drop: CGFloat = 0, face: () -> Void = {}) {
        ctx.saveGState()
        ctx.translateBy(x: 512, y: 250 - drop)
        ctx.rotate(by: angle)
        ctx.translateBy(x: -512, y: -250)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 44, color: rgb(0x000000, palette.shadow))
        ctx.addPath(rounded(card, 46)); ctx.setFillColor(rgb(color)); ctx.fillPath()
        ctx.restoreGState()
        face()
        ctx.restoreGState()
    }

    draw(palette.leftCard, angle: 0.29, drop: 40)
    draw(palette.rightCard, angle: -0.29, drop: 40)
    draw(palette.card, angle: 0) {
        let art = card.insetBy(dx: 36, dy: 36)
        ctx.saveGState()
        ctx.addPath(rounded(art, 22)); ctx.clip()
        gradient(ctx, palette.skyTop, palette.skyBottom, in: CGRect(x: art.minX, y: 420, width: art.width, height: art.maxY - 420))

        // The sun, with a halo, half way up behind the hills.
        ctx.setFillColor(rgb(palette.sun, 0.25)); ctx.fillEllipse(in: circle(512, 487, 162))
        ctx.setFillColor(rgb(palette.sun)); ctx.fillEllipse(in: circle(512, 487, 116))

        let far = CGMutablePath()
        far.move(to: CGPoint(x: art.minX, y: 455))
        far.addCurve(to: CGPoint(x: art.maxX, y: 475), control1: CGPoint(x: 450, y: 545), control2: CGPoint(x: 575, y: 330))
        far.addLine(to: CGPoint(x: art.maxX, y: art.minY))
        far.addLine(to: CGPoint(x: art.minX, y: art.minY))
        far.closeSubpath()
        ctx.addPath(far); ctx.setFillColor(rgb(palette.farHill)); ctx.fillPath()

        let near = CGMutablePath()
        near.move(to: CGPoint(x: art.minX, y: 315))
        near.addCurve(to: CGPoint(x: art.maxX, y: 370), control1: CGPoint(x: 420, y: 300), control2: CGPoint(x: 565, y: 480))
        near.addLine(to: CGPoint(x: art.maxX, y: art.minY))
        near.addLine(to: CGPoint(x: art.minX, y: art.minY))
        near.closeSubpath()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 8), blur: 24, color: rgb(0x000000, palette.shadow * 0.6))
        ctx.addPath(near); ctx.setFillColor(rgb(palette.nearHill)); ctx.fillPath()
        ctx.restoreGState()
        ctx.restoreGState()
    }

    let image = ctx.makeImage()!
    let url = outDir.appending(path: name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(url.path)")
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
render(Palette(top: 0x16808A, bottom: 0x2A2466, leftCard: 0x7CCBC2, rightCard: 0x9C90D8, card: 0xFDF5E4,
               skyTop: 0x6FBFCB, skyBottom: 0xFFE3AE, sun: 0xFFBE2E, farHill: 0x3D9B8B, nearHill: 0x1D5F6E, shadow: 0.34), to: "AppIcon.png")
render(Palette(top: 0x0E343C, bottom: 0x110D2C, leftCard: 0x3F8C87, rightCard: 0x5D5399, card: 0xEFE5CF,
               skyTop: 0x2C4F7C, skyBottom: 0xF2AE72, sun: 0xFFC640, farHill: 0x2C7A70, nearHill: 0x143F4E, shadow: 0.55), to: "AppIcon-Dark.png")
render(Palette(top: 0x3C3C3C, bottom: 0x1C1C1C, leftCard: 0xA8A8A8, rightCard: 0x7E7E7E, card: 0xF4F4F4,
               skyTop: 0x555555, skyBottom: 0x8C8C8C, sun: 0xFFFFFF, farHill: 0x676767, nearHill: 0x333333, shadow: 0.45), to: "AppIcon-Tinted.png")

let contents = """
{
  "images" : [
    { "filename" : "AppIcon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "AppIcon-Dark.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" },
    { "appearances" : [ { "appearance" : "luminosity", "value" : "tinted" } ], "filename" : "AppIcon-Tinted.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
"""
try contents.write(to: outDir.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
