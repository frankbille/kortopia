import Foundation
import Testing
@testable import CardScanner

private func read(_ lines: String...) -> [SavedScan] { SavedScan.read(Data(lines.joined(separator: "\n").utf8)) }

private func line(_ event: String, _ frame: String, _ card: String? = nil) -> String {
    #"{"event":"\#(event)","frame":"\#(frame)""# + (card.map { #","card":"\#($0)""# } ?? "") + "}"
}

private let scanned = line("scan", "1", "moss1-012")

private func truth(after events: String...) -> SavedScan.Truth? {
    SavedScan.read(Data(([scanned] + events).joined(separator: "\n").utf8)).first?.truth
}

struct ReadingTheScanLog {
    @Test func theLogOfTheInstalledApp() {
        let scans = read(
            #"{"card":"moss1-012","event":"scan","frame":"1","frames":2,"how":"number","margin":0.25,"ms":100,"similarity":0.5}"#,
            #"{"cards":["moss1-012","ja\/moss1-034"],"event":"choose","frame":"2"}"#,
            #"{"card":"moss1-012","event":"picked","frame":"2"}"#,
            #"{"card":"moss1-012","event":"wrong","frame":"1"}"#,
            #"{"event":"abandoned","frame":"3"}"#)
        #expect(scans.map(\.frame) == ["1", "2", "3"])
        #expect(scans.map(\.answer) == [.card("en/moss1-012"), .asked(["en/moss1-012", "ja/moss1-034"]), .gaveUp])
        #expect(scans.map(\.truth) == [.wrong, .unknown, .unknown])
        #expect(scans.map(\.right) == [nil, nil, nil])
        #expect(scans[0].line.how == "number" && scans[0].line.frames == 2 && scans[0].line.similarity == 0.5)
    }

    @Test func aScanOrAPickAloneSaysNothing() {
        #expect(truth() == .unknown)
        #expect(truth(after: line("picked", "1", "moss1-012")) == .unknown)
    }

    @Test func theLogOfThePrototype() {
        let scans = read(
            #"{"event":"launch","cameraMs":200,"readyMs":300,"scanningMs":400}"#,
            #"{"event":"scan","frame":"1","card":"moss1-012","how":"artwork","frames":4,"ms":90,"launchToReadyMs":300,"launchToCameraMs":200}"#,
            #"{"event":"missed","frame":"2"}"#,
            #"{"event":"scan","frame":"3","card":"moss1-034","how":"number only"}"#)
        #expect(scans.map(\.frame) == ["1", "3"])
        #expect(scans.map(\.answer) == [.card("en/moss1-012"), .card("en/moss1-034")])
        #expect(scans.map(\.line.how) == ["artwork", "number only"])
    }

    @Test func damagedLinesAreSkipped() {
        let scans = read(
            "not json", #"{"event":"scan","frame":"0","card":"moss1-0"#, "", #"{"event":"scan","frame":7,"card":"moss1-012"}"#,
            scanned, "[1,2]", line("confirmed", "1", "moss1-012"), line("scan", "2", "moss1-034"), #"{"event":"wrong","fra"#)
        #expect(scans.map(\.frame) == ["1", "2"])
        #expect(scans.map(\.truth) == [.confirmed("en/moss1-012"), .unknown])
    }

    @Test func theLastWordCounts() {
        let confirmed = line("confirmed", "1", "moss1-012"), undone = line("undone", "1"), wrong = line("wrong", "1", "moss1-012")
        let corrected = line("corrected", "1", "ja/moss1-034")
        #expect(truth(after: confirmed) == .confirmed("en/moss1-012"))
        #expect(truth(after: confirmed, undone) == .unknown)
        #expect(truth(after: confirmed, undone, confirmed) == .confirmed("en/moss1-012"))
        #expect(truth(after: wrong, corrected) == .corrected("ja/moss1-034"))
        #expect(truth(after: corrected, wrong) == .wrong)
        #expect(truth(after: wrong, undone) == .unknown)
    }

    @Test func eventsAboutAFrameThatIsNotThereChangeNothing() {
        let scans = read(line("confirmed", "2", "moss1-012"), scanned, line("wrong", "3"))
        #expect(scans.map(\.frame) == ["1"])
        #expect(scans.first?.truth == .unknown)
    }

    @Test func theFirstAnswerForAFrameStays() {
        let scans = read(scanned, line("scan", "1", "moss1-034"), line("abandoned", "1"))
        #expect(scans.map(\.answer) == [.card("en/moss1-012")])
    }

    @Test func idsGetTheirLanguage() {
        let scans = read(scanned, line("corrected", "1", "moss1-034"), line("scan", "2", "ja/moss1-034"), line("confirmed", "2", "ja/moss1-034"))
        #expect(scans.map(\.right) == ["en/moss1-034", "ja/moss1-034"])
        #expect(ScanLogLine.short("en/moss1-012") == "moss1-012")
        #expect(ScanLogLine.short("ja/moss1-034") == "ja/moss1-034")
    }
}

struct WhatIsSentOfTheScanLog {
    private func revision(_ events: String...) -> Int? { SavedScan.read(Data(([scanned] + events).joined(separator: "\n").utf8)).first?.revision }

    @Test func theRevisionIsTheNumberOfLinesAboutTheScan() {
        #expect(revision() == 1)
        #expect(revision(line("picked", "1", "moss1-012")) == 2)
        #expect(revision(line("confirmed", "1", "moss1-012"), line("undone", "1"), line("confirmed", "1", "moss1-012")) == 4)
        // Lines about other frames don't count, and nor do damaged ones.
        #expect(revision(line("confirmed", "2", "moss1-012"), "not json", #"{"event":"wrong","fra"#) == 1)
    }

    @Test func linesOfOtherVersionsAndDuplicatesCount() {
        #expect(revision(line("praised", "1")) == 2)
        #expect(revision(line("praised", "1"), line("praised", "2"), line("confirmed", "1", "moss1-012")) == 3)
        #expect(revision(line("scan", "1", "moss1-034")) == 2)
        #expect(revision(line("confirmed", "1", "moss1-012"), line("confirmed", "1", "moss1-012")) == 3)
    }

    @Test func onlyTheScansOfAPile() {
        let mine = #"{"event":"abandoned","frame":"2","pile":"a"}"#, theirs = #"{"event":"abandoned","frame":"3","pile":"b"}"#
        let log = Data([scanned, mine, theirs, line("confirmed", "2", "moss1-012"), line("wrong", "3")].joined(separator: "\n").utf8)
        #expect(SavedScan.read(log, pile: "a").map(\.frame) == ["2"])
        #expect(SavedScan.read(log, pile: "a").first?.revision == 2)
        #expect(SavedScan.read(log, pile: "b").map(\.truth) == [.wrong])
        #expect(SavedScan.read(log, pile: "c").isEmpty)
        // Without one, all of them, also the lines from before there were piles.
        #expect(SavedScan.read(log).map(\.frame) == ["1", "2", "3"])
        #expect(SavedScan.read(log).first?.line.pile == nil)
    }
}

struct WritingTheScanLog {
    @Test func everyFieldComesBack() throws {
        var line = ScanLogLine(.scan, frame: "1")
        line.card = "moss1-012"
        line.cards = ["moss1-012", "ja/moss1-034"]
        line.how = "numberOnly"
        (line.ms, line.frames, line.similarity, line.margin) = (100, 2, 0.5, 0.25)
        line.considered = [.init(card: "moss1-034", similarity: 0.5), .init(card: "moss1-012", similarity: 0.75)]
        line.numbers = ["12/198"]
        line.stamped = true
        (line.app, line.system, line.device, line.data) = ("1.0", "26.1", "iPhone", "1")
        line.pile = "a"
        let data = try JSONEncoder().encode(line)
        #expect(try JSONDecoder().decode(ScanLogLine.self, from: data) == line)
        // As they were, even when that isn't the order of their similarity.
        #expect(SavedScan.read(data).first?.line.considered?.map(\.card) == ["moss1-034", "moss1-012"])
    }
}
