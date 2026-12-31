import CardScanner
import CoreImage
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic
@testable import KortopiaKit

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee"), heracross = card("sv01-002", name: "Heracross", versions: ["holo"])

/// What is on the wire.
@Suite(.serialized) struct ScanResultsWireTests {
    private let phone = Collector(pictures: true)
    private var server: ScanServer { phone.server }
    private var results: ScanResults { phone.results }

    @Test func oneScanIsAllThatTheContractAsksFor() async throws {
        try await phone.join()
        let stamp = phone.scan()
        phone.log.confirmed(pineco.id, stamp: stamp)
        await results.send()
        let request = try #require(server.posts.first)
        #expect(request.headers["Content-Type"] == "application/json" && request.headers["Authorization"] == "Bearer key-mira")
        let body = try #require(try JSONSerialization.jsonObject(with: request.body ?? Data()) as? NSDictionary)
        let expected: NSDictionary = [
            "collection": 1,
            "scans": [[
                "id": phone.id(stamp), "revision": 2, "at": Int64(stamp)!, "app": "1.0 (12)", "system": "26.5", "device": "iPhone18,1",
                "data": "vision2-crop1/3", "answer": "card", "card": "en/sv01-001", "rule": "artwork", "frames": 4,
                "considered": [["card": "en/sv01-001", "similarity": 0.83], ["card": "en/sv08.5-074", "similarity": 0.71]],
                "numbers": ["1/198"], "truth": "confirmed", "rightCard": "en/sv01-001",
            ]],
        ]
        #expect(body == expected)
        #expect(server.faults.isEmpty && results.state.count == 1)
    }

    @Test func questionsAndGivingUpSayWhatTheyWere() async throws {
        try await phone.join()
        let asked = phone.stamp(), gaveUp = phone.stamp()
        let japanese = card("sv1-002", language: "ja")
        phone.log.choose([pineco, japanese], frames: 12, result: Collector.result([], printed: []), cards: 3, stamp: asked, frame: Collector.frame)
        phone.log.picked(japanese, stamp: asked)
        phone.log.confirmed(japanese.id, stamp: asked)
        phone.log.abandoned(frames: 9, result: nil, cards: 3, stamp: gaveUp, frame: Collector.frame)
        await results.send()
        let sent = server.sentScans
        #expect(sent.count == 2 && server.faults.isEmpty)
        #expect(sent[0]["answer"] as? String == "asked" && sent[0]["cards"] as? [String] == ["en/sv01-001", "ja/sv1-002"])
        #expect(sent[0]["revision"] as? Int == 3 && sent[0]["frames"] as? Int == 12 && sent[0]["rightCard"] as? String == "ja/sv1-002")
        #expect(sent[0]["card"] == nil && sent[0]["rule"] == nil && sent[0]["considered"] == nil && sent[0]["numbers"] == nil)
        #expect(sent[1]["answer"] as? String == "gave-up" && sent[1]["truth"] as? String == "unknown" && sent[1]["frames"] as? Int == 9)
        #expect(sent[1]["rightCard"] == nil && sent[1]["cards"] == nil && sent[1]["revision"] as? Int == 1)
    }

    @Test func nothingButWhatTheContractNamesIsInTheBytes() async throws {
        let secret = Card(id: "en/moss1-001", name: "SecretCardName", number: "001", setID: "moss1", setName: "SecretSetName", official: 98,
                          printed: nil, versions: ["normal"])
        try await phone.join()
        var stamps: [String] = []
        for _ in 0..<60 {
            var result = Collector.result([(secret, 0.9), (pineco, 0.4)], printed: ["1/98", "MIRA 1234 STREET", "12/98 hello", "mira@example.org", secret.name])
            result.stamped = true
            let stamp = phone.scan(secret, result: result)
            phone.log.confirmed(secret.id, stamp: stamp)
            stamps.append(stamp)
        }
        phone.log.flush()
        let picture = try Data(contentsOf: phone.log.frame(stamps[0]))
        #expect(picture.starts(with: [0xFF, 0xD8, 0xFF]))
        await results.send()
        await results.replay(with: ScanLog.data(3), while: { true }) { url in
            #expect(FileManager.default.fileExists(atPath: url.path))
            return ScanLog.line(.accept(secret, how: .number), Collector.result([(secret, 0.9)], printed: ["MIRA 1234 STREET"]), cards: 3,
                                source: phone.source)
        }
        #expect(server.posts.count == 2 && server.replayPosts.count == 2 && server.faults.isEmpty)

        let forbidden = ["JFIF", "MIRA 1234", "STREET", "hello", "mira@", "example.org", "SecretCardName", "SecretSetName", "mira", "frames/", ".jpg",
                         "log.jsonl", phone.scans.lastPathComponent, "\"ms\"", "margin", "stamped", "pile", stamps[0] + ".jpg"]
        for request in server.posts + server.replayPosts {
            let body = try #require(request.body)
            #expect(body.count < 64 * 1024 && request.headers["Content-Type"] == "application/json")
            #expect(body.range(of: Data([0xFF, 0xD8, 0xFF])) == nil && body.range(of: picture.prefix(32)) == nil)
            let text = String(decoding: body, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
            for word in forbidden + [String(picture.base64EncodedString().prefix(16)), "/9j/"] {
                #expect(!text.contains(word), "\(word) is in \(request.path)")
            }
            let allowed = Contract.scanKeys.union(Contract.replayKeys).union(["collection", "scans", "replays", "similarity"])
            #expect(Self.keys(try JSONSerialization.jsonObject(with: body)).isSubset(of: allowed))
            #expect(request.headers.values.allSatisfy { !$0.contains("SecretCardName") })
        }
        #expect(server.sentScans.first?["numbers"] as? [String] == ["1/98"])
    }

    private static func keys(_ value: Any) -> Set<String> {
        if let object = value as? [String: Any] { return object.values.reduce(into: Set(object.keys)) { $0.formUnion(keys($1)) } }
        return (value as? [Any])?.reduce(into: Set<String>()) { $0.formUnion(keys($1)) } ?? []
    }

    @Test func aScanIsSentOnceAKnownAnswerOrGivingUp() async throws {
        try await phone.join()
        let confirmed = phone.confirmedScan()
        let corrected = phone.scan()
        phone.log.wrong(pineco, stamp: corrected)
        phone.log.corrected(eevee, stamp: corrected)
        let gaveUp = phone.stamp()
        phone.log.abandoned(result: nil, cards: 3, stamp: gaveUp, frame: Collector.frame)
        phone.scan()
        let unanswered = phone.stamp()
        phone.log.choose([pineco, eevee], result: FrameResult(), cards: 3, stamp: unanswered, frame: Collector.frame)
        phone.log.picked(eevee, stamp: unanswered)
        let wrong = phone.scan()
        phone.log.wrong(pineco, stamp: wrong)
        await results.send()
        #expect(server.sentScans.compactMap { $0["id"] as? String } == [confirmed, corrected, gaveUp].map(phone.id))
        #expect(server.sentScans.compactMap { $0["truth"] as? String } == ["confirmed", "corrected", "unknown"])
        await results.send()
        #expect(server.posts.count == 1)
    }

    @Test func whatIsTakenBackOrChangedIsSentAgainWithAHigherRevision() async throws {
        try await phone.join()
        let stamp = phone.scan()
        let id = phone.id(stamp)
        let said: [(say: (ScanLog) -> Void, truth: String, right: String?)] = [
            ({ $0.confirmed(pineco.id, stamp: stamp) }, "confirmed", pineco.id),
            ({ $0.undone(stamp: stamp) }, "unknown", nil),
            ({ $0.confirmed(pineco.id, stamp: stamp) }, "confirmed", pineco.id),
            ({ $0.corrected(eevee, stamp: stamp) }, "corrected", eevee.id),
            ({ $0.wrong(eevee, stamp: stamp) }, "wrong", nil),
        ]
        for (number, step) in said.enumerated() {
            step.say(phone.log)
            await results.send()
            await results.send()
            #expect(server.posts.count == number + 1)
            let sent = try #require(server.sentScans.last)
            #expect(sent["id"] as? String == id && sent["revision"] as? Int == number + 2)
            #expect(sent["truth"] as? String == step.truth && sent["rightCard"] as? String == step.right)
            #expect(phone.stored(id)?.revision == number + 2 && phone.stored(id)?.truth == step.truth)
        }
        #expect(server.faults.isEmpty && results.state.count == 1)
    }

    /// Through the scan screen, as the user does it.
    @Test func whatTheUserDoesOnTheScanScreen() async throws {
        try await phone.join()
        let model = ScanModel(portfolio: portfolio(), log: phone.log, now: stepping())
        let stamp = phone.scan(how: .number)
        model.receive(ScanUpdate(event: .accept(pineco, how: .number), present: true, stamp: stamp))
        await results.send()
        #expect(server.posts.isEmpty)
        #expect(model.add())
        await results.send()
        #expect(model.undo())
        await results.send()
        model.reject()
        await results.send()
        model.correct(SavedCard(eevee))
        await results.send()
        #expect(server.sentScans.compactMap { $0["truth"] as? String } == ["confirmed", "unknown", "wrong", "corrected"])
        #expect(server.sentScans.last?["rightCard"] as? String == eevee.id)
        let revisions = server.sentScans.compactMap { $0["revision"] as? Int }
        #expect(revisions == [2, 3, 4, 5])
    }

    @Test func aLostAnswerFollowedByAnUndoLeavesTheServerNotKnowing() async throws {
        try await phone.join()
        let stamp = phone.confirmedScan()
        server.trouble("POST /me/scans", .lost)
        await results.send()
        #expect(phone.stored(phone.id(stamp))?.truth == "confirmed")
        phone.log.undone(stamp: stamp)
        phone.restart()
        await phone.results.send()
        #expect(phone.stored(phone.id(stamp))?.truth == "unknown" && server.user().scans.count == 1)
    }

    /// The same, when what was said next is refused: the server may still have the first, so it has to hear that it is taken back.
    @Test func anUndoAfterALostAnswerAndARefusalStillReachesTheServer() async throws {
        try await phone.join()
        let stamp = phone.confirmedScan()
        server.trouble("POST /me/scans", .lost)
        await results.send()
        server.change { _ = $0.unknownCards.insert("en/moss1-009") }
        phone.log.corrected(card("moss1-009"), stamp: stamp)
        await results.send()
        #expect(phone.stored(phone.id(stamp))?.truth == "confirmed")
        phone.log.undone(stamp: stamp)
        await results.send()
        #expect(phone.stored(phone.id(stamp))?.truth == "unknown")
    }

    @Test func manyGoInRequestsOfFiftyOneAtATime() async throws {
        try await phone.join()
        for _ in 0..<120 { phone.confirmedScan() }
        async let first: Void = results.send()
        async let second: Void = results.send()
        _ = await (first, second)
        #expect(server.sentBatches.map(\.count) == [50, 50, 20])
        #expect(server.change { $0.mostRunning } == 1 && server.user().scans.count == 120 && results.state.count == 120)
        #expect(Set(server.sentScans.compactMap { $0["id"] as? String }).count == 120)
    }

    @Test func aScanThatIsTooOldIsNotSent() async throws {
        try await phone.join()
        let day: Int64 = 86_400_000, now = Int64(phone.clock.time.timeIntervalSince1970 * 1000)
        let old = phone.scan(stamp: String(now - 400 * day))
        phone.log.confirmed(pineco.id, stamp: old)
        let young = phone.scan(stamp: String(now - 364 * day))
        phone.log.confirmed(pineco.id, stamp: young)
        await results.send()
        #expect(server.sentScans.compactMap { $0["id"] as? String } == [phone.id(young)])
    }

    @Test func linesThatCannotBeSentAreLeftOutQuietly() async throws {
        try await phone.join()
        let pile = try #require(results.pile).uuidString
        let good = phone.confirmedScan()
        phone.log.flush()
        // Each lacks one of what the app saves now, and the last has a name that isn't a time.
        let all = ["app": "1.0 (12)", "system": "26.5", "device": "iPhone18,1", "data": "vision2-crop1/3"]
        var lines = ["app", "system", "device", "data"].enumerated().map { index, missing in
            var line = all
            line[missing] = nil
            line.merge(["event": "abandoned", "frame": phone.stamp(), "pile": pile]) { $1 }
            return line
        }
        lines.append(all.merging(["event": "abandoned", "frame": "debug-1", "pile": pile]) { $1 })
        let file = try FileHandle(forWritingTo: phone.log.file)
        try file.seekToEnd()
        for line in lines { try file.write(contentsOf: JSONSerialization.data(withJSONObject: line) + Data("\n".utf8)) }
        try file.close()
        let after = phone.confirmedScan()
        await results.send()
        #expect(server.sentScans.compactMap { $0["id"] as? String } == [phone.id(good), phone.id(after)])
        #expect(server.faults.isEmpty)
    }
}

/// What the app does with each answer in the contract's table.
@Suite(.serialized) struct ScanResultsAnswerTests {
    private let phone = Collector()
    private var server: ScanServer { phone.server }
    private var results: ScanResults { phone.results }

    private func ids(_ batch: [[String: Any]]) -> [String] { batch.compactMap { $0["id"] as? String } }

    @Test(arguments: ["invalid", "unknown_card", "too_old"])
    func aRefusedScanIsNotSentAgainAsItIs(code: String) async throws {
        try await phone.join()
        let good = phone.confirmedScan(), bad = phone.confirmedScan(eevee)
        // The server's refusal of one of them, by a body of its own.
        let badID = phone.id(bad)
        let body = #"{"scans":1,"replays":0,"refused":[{"id":"\#(phone.id(bad))","code":"\#(code)","detail":""}]}"#
        let transport = server.transport
        let account = phone.connection.account
        let keys = KeysInMemory()
        try keys.save(SavedKey(key: "key-mira", since: Date()), for: account.id)
        let refusing = ServerConnection(account: account, keys: keys) { request in
            let answer = try await transport(request)
            guard request.httpMethod == "POST", String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains(badID) else { return answer }
            return (Data(body.utf8), answer.1)
        }
        let results = ScanResults(folder: phone.folder, log: phone.log, server: refusing) { [clock = phone.clock] in clock.time }
        await results.send()
        #expect(results.state.taken.keys.sorted() == [good] && results.state.refused == [bad: 2])
        await results.send()
        #expect(server.posts.count == 1)
        phone.log.undone(stamp: bad)
        phone.log.confirmed(eevee.id, stamp: bad)
        await results.send()
        #expect(ids(server.sentBatches.last ?? []) == [phone.id(bad)] && server.sentScans.last?["revision"] as? Int == 4)
    }

    @Test func afterADeleteOnAnotherDeviceNothingFromBeforeIsSent() async throws {
        try await phone.join()
        let sent = phone.confirmedScan()
        await results.send()
        let unsent = phone.confirmedScan(), old = results.pile
        server.deleteElsewhere()
        await results.send()
        #expect(results.pile != nil && results.pile != old && phone.log.pile == results.pile?.uuidString)
        #expect(results.state.count == 0 && results.state.taken.isEmpty && server.posts.count == 2)
        phone.log.corrected(eevee, stamp: sent)
        phone.log.undone(stamp: unsent)
        phone.log.confirmed(eevee.id, stamp: unsent)
        await results.send()
        #expect(server.posts.count == 2 && server.user().scans.isEmpty)
        let new = phone.confirmedScan()
        await results.send()
        #expect(ids(server.sentScans.suffix(1)) == [phone.id(new)] && server.user().scans.count == 1)
        let body = try #require(try JSONSerialization.jsonObject(with: server.posts.last?.body ?? Data()) as? [String: Any])
        #expect(body["collection"] as? Int == 2)
        phone.restart()
        await phone.results.send()
        #expect(server.posts.count == 3 && server.faults.isEmpty)
    }

    @Test func afterADeleteElsewhereTheNewNumberCanComeLater() async throws {
        try await phone.join()
        phone.confirmedScan()
        server.deleteElsewhere()
        server.trouble("GET /me/scans", .noAnswer, times: 2)
        await results.send()
        #expect(results.pile == nil && phone.log.pile == nil && results.isOn)
        let between = phone.confirmedScan()
        phone.restart()
        #expect(phone.log.pile == nil)
        await phone.results.send()
        #expect(phone.results.pile == nil)
        await phone.results.send()
        #expect(phone.results.pile != nil)
        let new = phone.confirmedScan()
        phone.log.confirmed(pineco.id, stamp: between)
        await phone.results.send()
        #expect(server.posts.count == 2 && ids(server.sentScans.suffix(1)) == [phone.id(new)])
    }

    @Test func aServerThatTakesNoMoreIsAskedAgainAfterADay() async throws {
        try await phone.join()
        for _ in 0..<60 { phone.confirmedScan() }
        server.change { $0.receiving = false }
        await results.send()
        #expect(results.isClosed && results.isOn && server.posts.count == 1)
        await results.send()
        results.opened()
        try await settle()
        #expect(server.posts.count == 1 && server.requests("GET /server").isEmpty)
        server.change { $0.receiving = true }
        phone.clock.time += ScanResults.look
        results.opened()
        try await eventually { !results.isClosed }
        await results.send()
        #expect(server.user().scans.count == 60)
    }

    @Test func aRequestThatIsWrongIsNotSentAgain() async throws {
        try await phone.join()
        for _ in 0..<60 { phone.confirmedScan() }
        server.trouble("POST /me/scans", .status(400, "invalid"))
        await results.send()
        #expect(server.sentBatches.map(\.count) == [50, 10] && server.user().scans.count == 10)
        await results.send()
        #expect(server.posts.count == 2 && results.state.refused.count == 50 && results.state.taken.count == 10)
    }

    @Test(arguments: [ScanServer.Trouble.status(400, nil), .status(401, "signed_out"), .status(500, nil), .status(503, "unavailable"),
                      .noAnswer, .status(429, "too_many")])
    func whatMayWorkLaterIsTriedAgainWithTheSame(trouble: ScanServer.Trouble) async throws {
        try await phone.join()
        for _ in 0..<60 { phone.confirmedScan() }
        server.trouble("POST /me/scans", trouble)
        await results.send()
        #expect(server.posts.count == 1 && results.state.refused.isEmpty)
        await results.send()
        #expect(server.sentBatches.map(\.count) == [50, 50, 10] && ids(server.sentBatches[0]) == ids(server.sentBatches[1]))
        #expect(server.user().scans.count == 60)
    }

    @Test func tooLargeARequestIsMadeSmaller() async throws {
        try await phone.join()
        for _ in 0..<40 { phone.confirmedScan() }
        // Room for about eight.
        server.change { $0.most = 3600 }
        await results.send()
        #expect(server.user().scans.count == 40 && results.state.refused.isEmpty && server.faults.isEmpty)
        let taken = server.posts.compactMap(\.body).filter { $0.count <= 3600 }
        #expect(taken.flatMap { ScanServer.list($0, "scans") }.count == 40)
    }

    @Test func oneThatIsTooLargeByItselfIsLeftOut() async throws {
        try await phone.join()
        let first = phone.confirmedScan()
        let many = (1...12).map { (card("moss1-\(100 + $0)"), Float(0.8) - Float($0) / 100) }
        let large = phone.scan(result: Collector.result(many))
        phone.log.confirmed(pineco.id, stamp: large)
        let last = phone.confirmedScan()
        server.change { $0.most = 700 }
        await results.send()
        #expect(server.user().scans.keys.sorted() == [first, last].map(phone.id).sorted())
        #expect(results.state.refused == [large: 2])
        let posts = server.posts.count
        await results.send()
        #expect(server.posts.count == posts)
    }

    @Test func deletingBeginsAfresh() async throws {
        try await phone.join()
        let sent = phone.confirmedScan()
        await results.send()
        let unsent = phone.confirmedScan(), old = results.pile
        #expect(results.state.count == 1)
        #expect(await results.deleteAll())
        #expect(results.state.count == 0 && results.pile != nil && results.pile != old && !results.deleting && server.user().scans.isEmpty)
        #expect(phone.log.pile == results.pile?.uuidString)
        phone.log.undone(stamp: sent)
        phone.log.corrected(eevee, stamp: unsent)
        await results.send()
        #expect(server.posts.count == 1)
        let new = phone.confirmedScan()
        await results.send()
        #expect(ids(server.sentScans.suffix(1)) == [phone.id(new)] && server.user().scans.count == 1)
    }

    @Test func anAnswerThatComesAfterDeletingChangesNothing() async throws {
        try await phone.join()
        for _ in 0..<60 { phone.confirmedScan() }
        server.hold("POST /me/scans")
        let sending = Task { await results.send() }
        try await eventually { server.change { $0.waiting } == 1 }
        #expect(await results.deleteAll())
        let deleted = results.state
        server.release()
        await sending.value
        try await settle()
        #expect(results.state == deleted && server.user().scans.isEmpty && server.posts.count == 1)
    }

    @Test func deletingWhileTurnedOff() async throws {
        try await phone.join()
        phone.confirmedScan()
        await results.send()
        results.say(false)
        #expect(results.isShown)
        #expect(await results.deleteAll())
        #expect(results.pile == nil && results.state.count == 0 && phone.log.pile == nil && server.user().scans.isEmpty)
        try await phone.join()
        await results.send()
        #expect(server.posts.count == 1)
    }

    @Test func aDeleteThatFailsChangesNothing() async throws {
        try await phone.join()
        phone.confirmedScan()
        await results.send()
        let before = results.state
        server.trouble("DELETE /me/scans", .noAnswer)
        #expect(await results.deleteAll() == false)
        #expect(results.state == before && !results.deleting && phone.log.pile == results.pile?.uuidString && server.user().scans.count == 1)
    }
}
