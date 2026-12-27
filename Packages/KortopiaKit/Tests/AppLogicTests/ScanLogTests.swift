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

    @Test func linesAsCardtoolReadsThem() throws {
        let log = ScanLog(directory: directory)
        log.scan(card(), how: .number, ms: 100, frames: 2, similarity: 0.5, margin: 0.25, stamp: "1", frame: frame)
        log.choose([card(), card("sv1-002", language: "ja")], stamp: "2", frame: frame)
        log.picked(card(), stamp: "2")
        log.wrong(card(), stamp: "1")
        log.abandoned(stamp: "3", frame: frame)
        log.flush()
        #expect(try lines() == [
            #"{"card":"sv01-001","event":"scan","frame":"1","frames":2,"how":"number","margin":0.25,"ms":100,"similarity":0.5}"#,
            #"{"cards":["sv01-001","ja\/sv1-002"],"event":"choose","frame":"2"}"#,
            #"{"card":"sv01-001","event":"picked","frame":"2"}"#,
            #"{"card":"sv01-001","event":"wrong","frame":"1"}"#,
            #"{"event":"abandoned","frame":"3"}"#,
        ])
        #expect(try frames() == ["1.jpg", "2.jpg", "3.jpg"])
        #expect(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func onlyTheNewestFramesAreKept() throws {
        let log = ScanLog(directory: directory, keep: 2)
        for stamp in ["1", "2", "3", "4"] { log.abandoned(stamp: stamp, frame: frame) }
        log.flush()
        #expect(try frames() == ["3.jpg", "4.jpg"])
        #expect(try lines().count == 4)
    }
}
