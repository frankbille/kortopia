import CardScanner
import CoreImage
import Foundation
import KortopiaKit

/// Frames and what was made of them, in the format `cardtool photos` reads: material for improving the scanner.
nonisolated final class ScanLog: Sendable {
    private struct Line: Encodable {
        var event: String
        var frame: String?
        var card: String?
        var cards: [String]?
        var how: String?
        var ms: Double?
        var frames: Int?
        var similarity: Float?
        var margin: Float?
    }

    let directory: URL
    private let keep: Int
    private let queue = DispatchQueue(label: "scan.log", qos: .utility)
    private let context = CIContext(options: [.cacheIntermediates: false])

    init(directory: URL, keep: Int = 300) {
        self.directory = directory
        self.keep = keep
    }

    static func stamp() -> String { String(Int(Date().timeIntervalSince1970 * 1000)) }

    /// How many frames are saved there, and what all of it takes. It only reads: the scans can't be made again.
    static func size(of directory: URL) async throws -> FolderSize {
        let bytes = try await FolderSize.of([directory]).bytes
        let frames = await Task.detached(priority: .utility) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "frames").path)) ?? []
            return names.count { $0.hasSuffix(".jpg") }
        }.value
        return FolderSize(files: frames, bytes: bytes)
    }

    func scan(_ card: Card, how: ScanTracker.Match, ms: Double, frames: Int, similarity: Float, margin: Float,
              stamp: String, frame: CIImage) {
        write(Line(event: "scan", frame: stamp, card: id(card), how: how.rawValue, ms: ms, frames: frames,
                   similarity: similarity, margin: margin), image: frame)
    }

    func choose(_ cards: [Card], stamp: String, frame: CIImage) {
        write(Line(event: "choose", frame: stamp, cards: cards.map(id)), image: frame)
    }

    func abandoned(stamp: String, frame: CIImage) { write(Line(event: "abandoned", frame: stamp), image: frame) }
    func picked(_ card: Card, stamp: String?) { write(Line(event: "picked", frame: stamp, card: id(card))) }
    func wrong(_ card: Card, stamp: String?) { write(Line(event: "wrong", frame: stamp, card: id(card))) }

    /// Waits until everything is written.
    func flush() { queue.sync {} }

    /// English ids are written without the language, as in the earlier logs.
    private func id(_ card: Card) -> String { card.language == "en" ? String(card.id.dropFirst(3)) : card.id }

    /// A failure only costs a line of the log: there is nobody to tell.
    private func write(_ line: Line, image: CIImage? = nil) {
        queue.async { [self] in
            let files = FileManager.default, frames = directory.appending(path: "frames")
            try? files.createDirectory(at: frames, withIntermediateDirectories: true)
            var folder = directory, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)

            if let image, let stamp = line.frame,
               let jpeg = context.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) {
                try? jpeg.write(to: frames.appending(path: "\(stamp).jpg"))
                let saved = (try? files.contentsOfDirectory(atPath: frames.path))?.sorted() ?? []
                for old in saved.dropLast(keep) { try? files.removeItem(at: frames.appending(path: old)) }
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard var data = try? encoder.encode(line) else { return }
            data.append(0x0A)
            let log = directory.appending(path: "log.jsonl")
            if let file = try? FileHandle(forWritingTo: log) {
                _ = try? file.seekToEnd()
                try? file.write(contentsOf: data)
                try? file.close()
            } else {
                try? data.write(to: log)
            }
        }
    }
}
