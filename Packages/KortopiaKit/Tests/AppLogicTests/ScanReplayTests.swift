import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee")

/// What a version of the scanner answers for the saved pictures.
@Suite(.serialized) struct ScanReplayTests {
    private let phone = Collector()
    private var server: ScanServer { phone.server }
    private var results: ScanResults { phone.results }
    private let data = ScanLog.data(3)

    /// The pictures that the scanner was asked about.
    private final class Asked { var frames: [String] = [] }
    private let asked = Asked()

    private func line(_ data: String? = nil, source: ScanSource? = nil) -> ScanLogLine {
        var line = ScanLog.line(.accept(eevee, how: .artwork), Collector.result(), cards: 3, source: source ?? phone.source)
        if let data { line.data = data }
        return line
    }

    private func replay(_ results: ScanResults? = nil, with data: String? = nil, answer: ((String) -> ScanLogLine?)? = nil,
                        while goOn: (() -> Bool)? = nil) async {
        let data = data ?? self.data
        await (results ?? self.results).replay(with: data, while: goOn ?? { true }) { url in
            let frame = url.deletingPathExtension().lastPathComponent
            asked.frames.append(frame)
            if let answer { return answer(frame) }
            return line(data)
        }
    }

    /// So many scans that the server has, with their right card.
    private func sent(_ count: Int) async throws -> [String] {
        try await phone.join()
        let stamps = (0..<count).map { _ in phone.confirmedScan() }
        await results.send()
        return stamps
    }

    private var scans: [String] { server.sentReplays.compactMap { $0["scan"] as? String } }

    @Test func eachScanWithAKnownCardIsAskedOnceForEachVersion() async throws {
        let stamps = try await sent(3)
        await replay()
        #expect(asked.frames == stamps && scans == stamps.map(phone.id))
        let first = try #require(server.sentReplays.first as NSDictionary?)
        let expected: NSDictionary = [
            "scan": phone.id(stamps[0]), "app": "1.0 (12)", "system": "26.5", "data": data, "answer": "card", "card": eevee.id, "rule": "artwork",
            "considered": [["card": "en/sv01-001", "similarity": 0.83], ["card": "en/sv08.5-074", "similarity": 0.71]], "numbers": ["1/198"],
        ]
        #expect(first == expected)
        await replay()
        #expect(asked.frames.count == 3 && server.replayPosts.count == 1 && server.faults.isEmpty)
        // Other cards, and then another version of the app.
        await replay(with: ScanLog.data(4))
        #expect(asked.frames.count == 6 && server.replayPosts.count == 2)
        phone.restart(source: ScanSource(app: "1.1 (14)", system: "26.5", device: "iPhone18,1"))
        await replay(phone.results, with: ScanLog.data(4)) { _ in line(ScanLog.data(4), source: phone.log.source) }
        #expect(asked.frames.count == 9 && server.sentReplays.last?["app"] as? String == "1.1 (14)")
        #expect(server.user().replays.count == 9 && server.faults.isEmpty)
    }

    @Test func onlyScansThatTheServerHasAndWhoseCardIsKnown() async throws {
        try await phone.join()
        let right = phone.confirmedScan()
        let gaveUp = phone.stamp()
        phone.log.abandoned(result: nil, cards: 3, stamp: gaveUp, frame: Collector.frame)
        let wrong = phone.confirmedScan()
        let gone = phone.confirmedScan()
        await results.send()
        phone.log.wrong(pineco, stamp: wrong)
        phone.log.flush()
        try FileManager.default.removeItem(at: phone.log.frame(gone))
        phone.confirmedScan()
        await replay()
        #expect(asked.frames == [right])
    }

    @Test func theyWaitForAScanThatHasNotReachedTheServer() async throws {
        try await phone.join()
        phone.confirmedScan()
        await replay()
        server.trouble("POST /me/scans", .lost)
        await results.send()
        await replay()
        #expect(asked.frames.isEmpty && server.replayPosts.isEmpty)
        await results.send()
        await replay()
        #expect(asked.frames.count == 1)
    }

    @Test func nothingWhenItIsNotAGoodMomentOrThereAreNoCards() async throws {
        _ = try await sent(2)
        await replay(while: { false })
        await results.replay(with: nil, while: { true }) { _ in Issue.record("asked"); return nil }
        #expect(asked.frames.isEmpty && server.replayPosts.isEmpty)
    }

    @Test func stoppedHalfwayItGoesOnFromThere() async throws {
        let stamps = try await sent(7)
        await replay(while: { asked.frames.count < 3 })
        #expect(asked.frames == Array(stamps.prefix(3)) && scans == stamps.prefix(3).map(phone.id))
        phone.restart()
        await replay(phone.results)
        #expect(asked.frames == stamps && scans == stamps.map(phone.id) && server.replayPosts.count == 2)
    }

    @Test func theyGoInRequestsOfFifty() async throws {
        _ = try await sent(120)
        await replay()
        #expect(server.replayPosts.map { ScanServer.list($0.body, "replays").count } == [50, 50, 20])
        #expect(server.replayPosts.allSatisfy { ($0.body?.count ?? .max) < 64 * 1024 } && server.faults.isEmpty)
    }

    @Test func threeFailingPicturesInARowStopIt() async throws {
        let stamps = try await sent(8)
        // Two that fail, one that works, and then nothing does.
        await replay { _ in asked.frames.count == 3 ? line() : nil }
        #expect(asked.frames == Array(stamps.prefix(6)) && scans == [phone.id(stamps[2])])
        await replay()
        #expect(Set(scans) == Set(stamps.map(phone.id)) && server.replayPosts.count == 2)
    }

    @Test func otherCardsOnTheWayStopIt() async throws {
        let stamps = try await sent(4)
        await replay { _ in line(asked.frames.count < 3 ? data : ScanLog.data(9)) }
        #expect(asked.frames == Array(stamps.prefix(3)) && scans == stamps.prefix(2).map(phone.id))
    }

    @Test func aScanThatTheServerNoLongerHasIsNotAskedAgain() async throws {
        let stamps = try await sent(2)
        server.change { $0.users["mira"]?.scans[phone.id(stamps[0])] = nil }
        await replay()
        #expect(server.user().replays.count == 1)
        await replay(with: ScanLog.data(4))
        #expect(asked.frames == stamps + [stamps[1]] && server.replayPosts.count == 2)
        await results.send()
        #expect(server.posts.count == 1)
    }

    @Test func turnedOffHalfwayNothingMoreIsSent() async throws {
        _ = try await sent(5)
        await replay { _ in
            if asked.frames.count == 2 { results.say(false) }
            return line()
        }
        #expect(asked.frames.count == 2 && server.replayPosts.isEmpty)
    }

    @Test func turnedOffWhileARequestIsOnItsWayNothingFollows() async throws {
        _ = try await sent(60)
        server.hold("POST /me/scans/replays")
        let replaying = Task { await replay() }
        try await eventually { server.change { $0.waiting } == 1 }
        results.say(false)
        let off = results.state
        server.release()
        await replaying.value
        try await settle()
        #expect(results.state == off && server.replayPosts.count == 1 && asked.frames.count == 50)
    }

    @Test func twoAtOnceDoNotDouble() async throws {
        let stamps = try await sent(3)
        async let first: Void = replay()
        async let second: Void = replay()
        _ = await (first, second)
        #expect(asked.frames == stamps && server.replayPosts.count == 1)
    }

    @Test func aFailedRequestIsAskedAboutAgain() async throws {
        let stamps = try await sent(2)
        server.trouble("POST /me/scans/replays", .status(503, "unavailable"))
        await replay()
        await replay()
        #expect(asked.frames == stamps + stamps && server.user().replays.count == 2)
    }
}
