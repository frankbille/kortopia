import CardScanner
import CoreImage
import Foundation
import KortopiaKit
import os

/// What scanned: saved with each scan, as it can't be found again later. Nothing about who.
nonisolated struct ScanSource: Sendable {
    /// Such as "1.0 (12)", "26.5.1" and "iPhone18,1".
    var app, system, device: String

    static var current: ScanSource {
        func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var name = utsname()
        uname(&name)
        let device = withUnsafeBytes(of: &name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return ScanSource(app: "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))",
                          system: "\(system.majorVersion).\(system.minorVersion)" + (system.patchVersion > 0 ? ".\(system.patchVersion)" : ""),
                          device: device)
    }
}

/// Frames and what was made of them, as `ScanLogLine` has it: material for improving the scanner. `SavedScan` reads it.
nonisolated final class ScanLog: Sendable {
    let directory: URL
    private let keep: Int
    let source: ScanSource
    /// Marks what is scanned from now on as something that may be sent, and whose it is: see `ScanResults`. Nil: it never is.
    var pile: String? {
        get { mark.withLock { $0 } }
        set { mark.withLock { $0 = newValue } }
    }
    private let mark = OSAllocatedUnfairLock(initialState: String?.none)
    private let queue = DispatchQueue(label: "scan.log", qos: .utility)
    /// One for all logs: each has a queue of its own in the graphics driver, which on GitHub's Macs crashes when there are many, as in the tests.
    private static let context = CIContext(options: [.cacheIntermediates: false])

    init(directory: URL, keep: Int = 300, source: ScanSource = .current) {
        self.directory = directory
        self.keep = keep
        self.source = source
    }

    var file: URL { directory.appending(path: "log.jsonl") }
    func frame(_ stamp: String) -> URL { directory.appending(path: "frames/\(stamp).jpg") }

    /// The names of the scans whose picture is still there.
    @concurrent func savedFrames() async -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "frames").path)) ?? []
        return Set(names.filter { $0.hasSuffix(".jpg") }.map { String($0.dropLast(4)) })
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

    /// - Parameters:
    ///   - result: what the saved frame showed.
    ///   - count: how many cards the scanner had.
    func scan(_ card: Card, how: ScanTracker.Match, ms: Double, frames: Int, result: FrameResult, cards count: Int, stamp: String, frame: CIImage) {
        write(.scan, stamp, image: frame) { [source, pile] line in
            line = Self.line(.accept(card, how: how), result, cards: count, source: source)
            (line.ms, line.frames, line.pile) = (ms, frames, pile)
            (line.similarity, line.margin) = (result.candidates.first?.similarity ?? 0, result.margin)
        }
    }

    func choose(_ cards: [Card], frames: Int? = nil, result: FrameResult, cards count: Int, stamp: String, frame: CIImage) {
        write(.choose, stamp, image: frame) { [source, pile] line in
            line = Self.line(.choose(cards), result, cards: count, source: source)
            (line.frames, line.pile) = (frames, pile)
        }
    }

    /// - Parameters:
    ///   - result: of the last frame that showed the card.
    ///   - isWhole: it was compared with all the cards there are. Otherwise the card may be one that is still being fetched. That isn't the scanner
    ///     giving up, and nothing that is sent could say so: it is saved, and never sent.
    func abandoned(frames: Int? = nil, result: FrameResult?, cards count: Int, isWhole: Bool = true, stamp: String, frame: CIImage) {
        write(.abandoned, stamp, image: frame) { [source, pile = isWhole ? pile : nil] line in
            line = Self.line(.abandoned, result, cards: count, source: source)
            (line.frames, line.pile) = (frames, pile)
        }
    }

    /// What the scanner answered, as it is saved. Also for a replay, which only is sent.
    static func line(_ answer: ScanTracker.Event, _ result: FrameResult?, cards count: Int, source: ScanSource) -> ScanLogLine {
        var line: ScanLogLine
        switch answer {
        case .accept(let card, let how):
            line = ScanLogLine(.scan, frame: nil)
            (line.card, line.how) = (id(card), how.rawValue)
        case .choose(let cards):
            line = ScanLogLine(.choose, frame: nil)
            line.cards = cards.map(id)
        case .none, .abandoned: line = ScanLogLine(.abandoned, frame: nil)
        }
        describe(&line, result, count, source)
        return line
    }

    // What the user did about a scan. `ScanLogLine.Event` says what each means.

    func picked(_ card: Card, stamp: String?) { write(.picked, stamp) { $0.card = Self.id(card) } }
    func wrong(_ card: Card, stamp: String?) { write(.wrong, stamp) { $0.card = Self.id(card) } }
    func confirmed(_ cardID: String, stamp: String) { write(.confirmed, stamp) { $0.card = ScanLogLine.short(cardID) } }
    func corrected(_ card: Card, stamp: String) { write(.corrected, stamp) { $0.card = Self.id(card) } }
    func undone(stamp: String) { write(.undone, stamp) }

    /// Waits until everything is written.
    func flush() { queue.sync {} }

    private static func id(_ card: Card) -> String { ScanLogLine.short(card.id) }

    private static func describe(_ line: inout ScanLogLine, _ result: FrameResult?, _ count: Int, _ source: ScanSource) {
        if let result {
            // A card that isn't known may be left with only those that have its picture.
            let considered = result.candidates.isEmpty ? result.samePicture : result.candidates
            if !considered.isEmpty { line.considered = considered.map { .init(card: id($0.card), similarity: $0.similarity) } }
            if !result.printed.isEmpty { line.numbers = result.printed }
            if result.stamped { line.stamped = true }
        }
        (line.app, line.system, line.device) = (source.app, source.system, source.device)
        line.data = data(count)
    }

    /// What the scanner compares with.
    static func data(_ cards: Int) -> String { "\(CardRecognizer.method)/\(cards)" }

    /// The line is made and written behind the scanning. A failure only costs a line of the log: there is nobody to tell.
    private func write(_ event: ScanLogLine.Event, _ stamp: String?, image: CIImage? = nil,
                       fill: @escaping @Sendable (inout ScanLogLine) -> Void = { _ in }) {
        queue.async { [self] in
            var line = ScanLogLine(event, frame: stamp)
            fill(&line)
            line.frame = stamp
            let files = FileManager.default, frames = directory.appending(path: "frames")
            try? files.createDirectory(at: frames, withIntermediateDirectories: true)
            var folder = directory, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)

            if let image, let stamp = line.frame,
               let jpeg = Self.context.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) {
                try? jpeg.write(to: frames.appending(path: "\(stamp).jpg"))
                let saved = (try? files.contentsOfDirectory(atPath: frames.path))?.sorted() ?? []
                for old in saved.dropLast(keep) { try? files.removeItem(at: frames.appending(path: old)) }
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard var data = try? encoder.encode(line) else { return }
            data.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: file) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: file)
            }
        }
    }
}
