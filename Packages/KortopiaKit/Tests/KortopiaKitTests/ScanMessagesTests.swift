import Foundation
import Testing
@testable import KortopiaKit

private func answer(_ kind: SentAnswer.Kind = .gaveUp, app: String? = "1.0 (12)", system: String? = "26.5", data: String? = "vision2-crop1/42600",
                    considered: [(card: String, similarity: Float)] = [], numbers: [String] = []) -> SentAnswer? {
    SentAnswer(kind, app: app, system: system, data: data, considered: considered, numbers: numbers)
}

private func scan(revision: Int = 1, at: Int64 = 1_907_755_200_000, device: String? = "iPhone18,1", frames: Int? = nil,
                  truth: SentScan.Truth = .unknown) -> SentScan? {
    SentScan(id: UUID(), revision: revision, at: at, device: device, frames: frames, answer: answer()!, truth: truth)
}

private func json(_ value: some Encodable) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
}

private func ids(_ count: Int) -> [String] { (1...count).map { "en/moss1-\(100 + $0)" } }

/// Only what has the form in the server's contract gets into a message.
struct ScanMessageFormTests {
    @Test(arguments: ["1", "1.0", "1.0.2.3", "1.0 (12)", "99999.0 (1234567890.1.2)"])
    func appVersions(app: String) { #expect(answer(app: app) != nil) }

    @Test(arguments: [nil, "", "?", "? (?)", "1.0 (12) beta", "1.0(12)", "1.0.0.0.0", "1.0 (12)\n", "١.0", "1.0 (mira)", "100000"])
    func notAppVersions(app: String?) { #expect(answer(app: app) == nil) }

    @Test(arguments: ["26", "26.5", "26.5.1"])
    func systems(system: String) { #expect(answer(system: system) != nil) }

    @Test(arguments: [nil, "", "26.5 beta", "iOS 26", "26.5\n", "12345.0"])
    func notSystems(system: String?) { #expect(answer(system: system) == nil) }

    @Test(arguments: ["vision2-crop1/42600", "a/0"])
    func datas(data: String) { #expect(answer(data: data) != nil) }

    @Test(arguments: [nil, "", "vision2-crop1", "Vision/1", "a/123456789", "a/1\n", "a b/1"])
    func notDatas(data: String?) { #expect(answer(data: data) == nil) }

    @Test(arguments: ["iPhone18,1", "iPad16_3", "arm64"])
    func devices(device: String) { #expect(scan(device: device) != nil) }

    @Test(arguments: [nil, "", "iPhone", "Mira's iPhone", "iPhone18,1\n", "x86_64 mira"])
    func notDevices(device: String?) { #expect(scan(device: device) == nil) }

    @Test(arguments: ["en/moss1-001", "ja/SV8a-074", "zh-tw/moss1-001", "en/ex1-!?"])
    func cards(card: String) throws {
        #expect(try json(#require(answer(.card(card, rule: "artwork"))))["card"] as? String == card)
        #expect(scan(truth: .confirmed(card)) != nil && scan(truth: .corrected(card)) != nil)
    }

    @Test(arguments: ["", "moss1-001", "en/", "en/..", "en/a b", "en/a;b", "en/a/b", "en/moss1-001\n", "EN/moss1-001",
                      "en/" + String(repeating: "a", count: 101)])
    func notCards(card: String) {
        #expect(answer(.card(card, rule: "artwork")) == nil && answer(.asked([card])) == nil)
        #expect(scan(truth: .confirmed(card)) == nil && scan(truth: .corrected(card)) == nil)
        #expect(answer(considered: [(card, 0.5)])?.considered == nil)
    }

    @Test(arguments: ["number", "artwork", "numberOnly", "rule2"])
    func rules(rule: String) { #expect(answer(.card("en/moss1-001", rule: rule)) != nil) }

    @Test(arguments: ["", "number only", "Number", "a-b", String(repeating: "a", count: 31)])
    func notRules(rule: String) { #expect(answer(.card("en/moss1-001", rule: rule)) == nil) }

    @Test(arguments: ["1", "12/98", "123/456", "4a", "60a/122", "TG1/TG30", "SVP 45", "SVP45", "12/SV-P", "001/SM-P"])
    func numbers(number: String) { #expect(answer(numbers: [number])?.numbers == [number]) }

    @Test(arguments: ["", "MIRA 1234 STREET", "MIRA 1234", "12/98 hello", "mira@example.org", "1234", "12/98\n", "\n12/98", " 12/98", "12 /98",
                      "1\u{301}2/98", "12/98\u{301}", "１２/９８", "ABCDE 1", "12/SV-PX", "ABCD 123a/ABCD123"])
    func notNumbers(number: String) {
        #expect(answer(numbers: [number]).map { $0.numbers == nil } == true)
    }

    @Test func thirteenCharactersAreTooManyForANumber() {
        #expect(answer(numbers: ["SV 123/TG1234"])?.numbers == nil)
        #expect(answer(numbers: ["ABCD123/TG123"])?.numbers == nil)
        #expect(answer(numbers: ["ABC123/TG123"])?.numbers == ["ABC123/TG123"])
    }

    @Test func numbersAreSentOnceAndTwelveAtMost() {
        let read = (1...20).map { "\($0)/98" }
        #expect(answer(numbers: ["1/98", "MIRA"] + read)?.numbers == Array(read.prefix(12)))
    }

    @Test func theCardsAskedAboutAreOnceEachAndTwelveAtMost() throws {
        let asked = try #require(answer(.asked(["nonsense", ids(20)[0]] + ids(20))))
        #expect(asked.cards == Array(ids(20).prefix(12)))
        #expect(answer(.asked([])) == nil && answer(.asked(["nonsense"])) == nil)
    }

    @Test func theTwelveBestAreSent() throws {
        let cards = ids(20).map { (card: $0, similarity: Float(0.5)) }
        let sent = try #require(answer(.card(ids(20)[11], rule: "artwork"), considered: cards))
        #expect(sent.considered?.map(\.card) == Array(ids(20).prefix(12)))
    }

    @Test(arguments: [12, 19])
    func theCardThatWasAnsweredWithIsAlwaysAmongThem(place: Int) throws {
        let cards = ids(20).map { (card: $0, similarity: Float(0.5)) }
        let considered = try #require(answer(.card(ids(20)[place], rule: "artwork"), considered: cards)?.considered)
        #expect(considered.map(\.card) == Array(ids(20).prefix(11)) + [ids(20)[place]])
    }

    @Test func aCardIsConsideredOnce() {
        let sent = answer(considered: [("en/a-1", 0.9), ("en/a-1", 0.8), ("en/a-2", 0.7)])
        #expect(sent?.considered == [.init(card: "en/a-1", similarity: 0.9), .init(card: "en/a-2", similarity: 0.7)])
    }

    @Test(arguments: [Float.nan, .infinity, -.infinity, 1.02, -1.02])
    func aSimilarityThatCannotBeIsLeftOut(similarity: Float) throws {
        let sent = try #require(answer(considered: [("en/a-1", similarity), ("en/a-2", 0.5)]))
        #expect(sent.considered == [.init(card: "en/a-2", similarity: 0.5)])
        _ = try JSONEncoder().encode(sent)
    }

    @Test func similaritiesAreInTenThousandths() {
        let sent = answer(considered: [("en/a-1", 0.123456), ("en/a-2", 1.0000001), ("en/a-3", -0.99999)])
        #expect(sent?.considered?.map(\.similarity) == [0.1235, 1, -1])
    }

    @Test func nothingIsAnEmptyList() throws {
        let fields = try json(#require(answer()))
        #expect(Set(fields.keys) == ["app", "system", "data", "answer"] && fields["answer"] as? String == "gave-up")
    }

    @Test func revisionsTimesAndFrames() throws {
        #expect(scan(revision: 0) == nil && scan(revision: 1_000_001) == nil && scan(at: 0) == nil)
        #expect(scan(revision: 1_000_000) != nil)
        for frames in [0, -1, 1_000_001] { #expect(try json(#require(scan(frames: frames)))["frames"] == nil) }
        #expect(try json(#require(scan(frames: 4)))["frames"] as? Int == 4)
    }

    @Test func aScanAndAReplayAsTheyAreSent() throws {
        let id = UUID()
        let said = try #require(answer(.card("en/moss1-001", rule: "artwork")))
        let sent = try json(#require(SentScan(id: id, revision: 2, at: 5, device: "iPhone18,1", frames: nil, answer: said, truth: .wrong)))
        #expect(Set(sent.keys) == ["id", "revision", "at", "app", "system", "device", "data", "answer", "card", "rule", "truth"])
        #expect(sent["id"] as? String == id.uuidString.lowercased() && sent["truth"] as? String == "wrong")
        let replay = try json(SentReplay(scan: id, answer: said))
        #expect(Set(replay.keys) == ["scan", "app", "system", "data", "answer", "card", "rule"])
        #expect(replay["scan"] as? String == id.uuidString.lowercased())
    }

    @Test func theIdIsAUUIDOfVersionFive() throws {
        let dns = try #require(UUID(uuidString: "6ba7b810-9dad-11d1-80b4-00c04fd430c8"))
        #expect(UUID("www.example.com", in: dns).uuidString.lowercased() == "2ed6657d-e927-568b-95e1-2665a8aea6a2")
        #expect(UUID("1", in: dns) != UUID("2", in: dns) && UUID("1", in: dns) != UUID("1", in: UUID()))
    }
}
