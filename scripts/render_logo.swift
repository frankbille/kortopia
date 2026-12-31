import AppKit
import Foundation

// Renders the grading companies' logos to PNG for the app, keeping their transparent background.
// Usage: swift render_logo.swift <folder with <code>.<png|svg|pdf>> <destination folder>
// One lowercase <code>.png per file, with the height kept by aspect ratio.
// SVG and PDF files are always 512 pixels wide; PNG files keep their pixel size up to 512 pixels wide.
// A file that can't be read is skipped with a warning; the script never fails the build.

let width = 512

guard CommandLine.arguments.count == 3 else {
    fputs("render_logo: expected <source folder> <destination folder>\n", stderr)
    exit(0)
}
let source = URL(fileURLWithPath: CommandLine.arguments[1]), destination = URL(fileURLWithPath: CommandLine.arguments[2])

for file in (try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? [] {
    let code = file.deletingPathExtension().lastPathComponent.lowercased()
    let pathExtension = file.pathExtension.lowercased()
    guard ["png", "svg", "pdf"].contains(pathExtension), let data = try? Data(contentsOf: file),
          let image = NSImage(data: data) else {
        fputs("render_logo: could not read \(file.lastPathComponent), skipped\n", stderr)
        continue
    }
    let size: NSSize
    if pathExtension == "png" {
        guard let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
            fputs("render_logo: could not read \(file.lastPathComponent), skipped\n", stderr)
            continue
        }
        size = NSSize(width: CGFloat(bitmap.pixelsWide), height: CGFloat(bitmap.pixelsHigh))
    } else {
        size = image.size
    }
    guard size.width > 0, size.height > 0 else { continue }
    let scale = pathExtension == "png" ? min(1, CGFloat(width) / size.width) : CGFloat(width) / size.width
    let pixelWidth = max(1, Int((size.width * scale).rounded())), pixelHeight = max(1, Int((size.height * scale).rounded()))
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelWidth, pixelsHigh: pixelHeight,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.clear.setFill()
    NSBezierPath(rect: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)).fill()
    image.draw(in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight), from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { continue }
    do {
        try png.write(to: destination.appendingPathComponent("\(code).png"))
    } catch {
        fputs("render_logo: could not write \(code).png: \(error.localizedDescription)\n", stderr)
    }
}
