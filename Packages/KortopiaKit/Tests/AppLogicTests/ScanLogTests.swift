import CardScanner
import CoreImage
import Foundation
import Testing
@testable import AppLogic

struct ScanLogFiles {
    let directory = FileManager.default.temporaryDirectory.appending(path: "ScanLogTests-\(UUID().uuidString)")
    let frame = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 108, height: 192))

    private func lines() throws -> [String] {
        try String(contentsOf: directory.appending(path: "log.jsonl"), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    private func frames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "frames").path).sorted()
    }

    private let source = ScanSource(app: "1.0 (12)", system: "26.5", device: "iPhone18,1")

    @Test func linesAsCardtoolReadsThem() throws {
        let log = ScanLog(directory: directory, source: source)
        let japanese = card("sv1-002", language: "ja")
        var result = FrameResult(candidates: [Candidate(card: card(), similarity: 0.5), Candidate(card: japanese, similarity: 0.25)], printed: ["1/198"])
        result.stamped = true
        log.scan(card(), how: .number, ms: 100, frames: 2, result: result, cards: 3, stamp: "1", frame: frame)
        log.choose([card(), japanese], result: FrameResult(), cards: 3, stamp: "2", frame: frame)
        log.picked(card(), stamp: "2")
        log.wrong(card(), stamp: "1")
        log.confirmed("en/sv01-001", stamp: "2")
        log.corrected(japanese, stamp: "1")
        log.undone(stamp: "2")
        log.abandoned(result: nil, cards: 3, stamp: "3", frame: frame)
        log.flush()
        let by = #""data":"vision2-crop1\/3","device":"iPhone18,1""#
        #expect(try lines() == [
            #"{"app":"1.0 (12)","card":"sv01-001","considered":[{"card":"sv01-001","similarity":0.5},{"card":"ja\/sv1-002","similarity":0.25}],"#
                + by + #","event":"scan","frame":"1","frames":2,"how":"number","margin":0.25,"ms":100,"numbers":["1\/198"],"similarity":0.5,"#
                + #""stamped":true,"system":"26.5"}"#,
            #"{"app":"1.0 (12)","cards":["sv01-001","ja\/sv1-002"],"# + by + #","event":"choose","frame":"2","system":"26.5"}"#,
            #"{"card":"sv01-001","event":"picked","frame":"2"}"#,
            #"{"card":"sv01-001","event":"wrong","frame":"1"}"#,
            #"{"card":"sv01-001","event":"confirmed","frame":"2"}"#,
            #"{"card":"ja\/sv1-002","event":"corrected","frame":"1"}"#,
            #"{"event":"undone","frame":"2"}"#,
            #"{"app":"1.0 (12)","# + by + #","event":"abandoned","frame":"3","system":"26.5"}"#,
        ])
        #expect(try frames() == ["1.jpg", "2.jpg", "3.jpg"])
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let scans = SavedScan.read(try Data(contentsOf: directory.appending(path: "log.jsonl")))
        #expect(scans.map(\.truth) == [.corrected("ja/sv1-002"), .unknown, .unknown])
    }

    @Test func withoutCandidatesTheCardsWithTheSamePictureAreTheConsideredOnes() throws {
        let log = ScanLog(directory: directory, source: source)
        var result = FrameResult()
        result.samePicture = [Candidate(card: card("sv1-002", language: "ja"), similarity: 0.25)]
        log.abandoned(result: result, cards: 3, stamp: "1", frame: frame)
        log.flush()
        #expect(try lines().first?.contains(#""considered":[{"card":"ja\/sv1-002","similarity":0.25}]"#) == true)
    }

    /// The lines of the app that is installed now, which the new ones go after.
    @Test func anEarlierLogIsGoneOnWith() throws {
        let file = directory.appending(path: "log.jsonl")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("""
            {"card":"sv01-001","event":"scan","frame":"1","frames":2,"how":"number","margin":0.25,"ms":100,"similarity":0.5}
            {"card":"sv01-001","event":"wrong","frame":"1"}

            """.utf8).write(to: file)
        let log = ScanLog(directory: directory, source: source)
        log.scan(card(), how: .artwork, ms: 1, frames: 1, result: FrameResult(), cards: 1, stamp: "2", frame: frame)
        log.confirmed("en/sv01-001", stamp: "2")
        log.flush()
        #expect(SavedScan.read(try Data(contentsOf: file)).map(\.truth) == [.wrong, .confirmed("en/sv01-001")])
    }

    @Test func aScanSaysWhatScannedIt() {
        let source = ScanSource.current
        #expect(!source.app.isEmpty && !source.device.isEmpty)
        #expect(source.system.first?.isNumber == true)
    }

    @Test func aLineSaysHowManyFramesItTookAndWhoseItIs() throws {
        let log = ScanLog(directory: directory, source: source)
        log.scan(card(), how: .number, ms: 1, frames: 1, result: FrameResult(), cards: 3, stamp: "1", frame: frame)
        log.pile = "a"
        log.scan(card(), how: .number, ms: 1, frames: 2, result: FrameResult(), cards: 3, stamp: "2", frame: frame)
        log.choose([card()], frames: 12, result: FrameResult(), cards: 3, stamp: "3", frame: frame)
        log.abandoned(frames: 9, result: nil, cards: 3, stamp: "4", frame: frame)
        log.confirmed("en/sv01-001", stamp: "2")
        log.pile = nil
        log.abandoned(result: nil, cards: 3, stamp: "5", frame: frame)
        log.flush()
        let file = try Data(contentsOf: directory.appending(path: "log.jsonl"))
        let scans = SavedScan.read(file)
        #expect(scans.map(\.line.frames) == [1, 2, 12, 9, nil])
        #expect(scans.map(\.line.pile) == [nil, "a", "a", "a", nil])
        #expect(SavedScan.read(file, pile: "a").map(\.frame) == ["2", "3", "4"])
        // Only the line of the scan itself says whose it is.
        #expect(try lines().filter { $0.contains(#""pile":"a""#) }.count == 3)
    }

    @Test func savedFramesAreTheOnesWhosePictureIsThere() async throws {
        let log = ScanLog(directory: directory, keep: 2, source: source)
        #expect(await log.savedFrames().isEmpty)
        for stamp in ["1", "2", "3"] { log.abandoned(result: nil, cards: 0, stamp: stamp, frame: frame) }
        log.flush()
        #expect(await log.savedFrames() == ["2", "3"])
    }

    @Test func onlyTheNewestFramesAreKept() throws {
        let log = ScanLog(directory: directory, keep: 2)
        for stamp in ["1", "2", "3", "4"] { log.abandoned(result: nil, cards: 0, stamp: stamp, frame: frame) }
        log.flush()
        #expect(try frames() == ["3.jpg", "4.jpg"])
        #expect(try lines().count == 4)
    }
}
