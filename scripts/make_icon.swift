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

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, 1])!
}

struct Palette {
    var background, frame, card: UInt32
    var stripes: [UInt32]   // from the top
    var firstLine, secondLine: UInt32
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fill(_ ctx: CGContext, _ path: CGPath, _ color: UInt32) {
    ctx.addPath(path); ctx.setFillColor(rgb(color)); ctx.fillPath()
}

/// The card the camera has found: a card with a shiny picture and two lines of text, slightly turned, inside
/// the four corners of a camera frame. Drawn with y downwards.
func render(_ palette: Palette, to name: String) {
    let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.translateBy(x: 0, y: size)
    ctx.scaleBy(x: 1, y: -1)
    ctx.setFillColor(rgb(palette.background))
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

    // The camera frame: one corner, mirrored into the other three.
    ctx.setStrokeColor(rgb(palette.frame))
    ctx.setLineWidth(74)
    ctx.setLineCap(.round)
    for (x, y, dx, dy) in [(150.0, 146.0, 1.0, 1.0), (874, 146, -1, 1), (150, 878, 1, -1), (874, 878, -1, -1)] {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: dx, y: dy)
        ctx.move(to: CGPoint(x: 0, y: 170))
        ctx.addLine(to: CGPoint(x: 0, y: 96))
        ctx.addQuadCurve(to: CGPoint(x: 96, y: 0), control: .zero)
        ctx.addLine(to: CGPoint(x: 170, y: 0))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // The card, turned ten degrees around the middle.
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: 10 * .pi / 180)
    ctx.translateBy(x: -512, y: -512)
    fill(ctx, rounded(297, 210, 430, 604, 72), palette.card)

    // The picture: the first colour all over, and the others as slanted bands on top of it.
    ctx.saveGState()
    ctx.addPath(rounded(345, 258, 334, 280, 34))
    ctx.clip()
    ctx.setFillColor(rgb(palette.stripes[0]))
    ctx.fill(CGRect(x: 345, y: 258, width: 334, height: 280))
    // Each band's height at x = 200, top and bottom; it rises 540 towards x = 824.
    let bands: [(top: CGFloat, bottom: CGFloat)] = [(555, 636), (635, 713), (712, 791), (790, 1090)]
    for (band, color) in zip(bands, palette.stripes.dropFirst()) {
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 200, y: band.top), CGPoint(x: 824, y: band.top - 540),
                                CGPoint(x: 824, y: band.bottom - 540), CGPoint(x: 200, y: band.bottom)])
        path.closeSubpath()
        fill(ctx, path, color)
    }
    ctx.restoreGState()

    fill(ctx, rounded(345, 586, 334, 68, 34), palette.firstLine)
    fill(ctx, rounded(345, 698, 200, 68, 34), palette.secondLine)

    let image = ctx.makeImage()!
    let url = outDir.appending(path: name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(url.path)")
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let colorStripes: [UInt32] = [0xFF6B57, 0xFFC53D, 0xFFF0C2, 0x5FD6C0, 0x8F7BFF]
render(Palette(background: 0x26235F, frame: 0xFFF6E3, card: 0xFFF6E3, stripes: colorStripes,
               firstLine: 0x26235F, secondLine: 0x8F7BFF), to: "AppIcon.png")
render(Palette(background: 0x0F0E24, frame: 0xD9D2C3, card: 0xFFF6E3, stripes: colorStripes,
               firstLine: 0x26235F, secondLine: 0x8F7BFF), to: "AppIcon-Dark.png")
render(Palette(background: 0x000000, frame: 0xC8C8C8, card: 0xFFFFFF, stripes: [0x6A6A6A, 0xA8A8A8, 0xDADADA, 0x8C8C8C, 0x4A4A4A],
               firstLine: 0x1E1E1E, secondLine: 0x8A8A8A), to: "AppIcon-Tinted.png")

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
