import CardScanner
import CoreImage
import Foundation
import Testing
@testable import AppLogic

private let japanese = card("moss1-012", name: "Pebblit", language: "ja"), english = card("moss1-034", name: "Pebblit")
private let other = card("moss2-007", name: "Fernling")

/// What is sent when a card isn't in Kortopia: from the frames that the scanner saw to the bytes on the wire.
@Suite(.serialized) struct ScanResultsOutcomesTests {
    private final class Updates { var all: [ScanUpdate] = [] }

    private let phone = Collector()
    private let pipeline: ScanPipeline
    private let updates = Updates()
    private var server: ScanServer { phone.server }

    init() {
        pipeline = ScanPipeline(log: phone.log)
        pipeline.load { nil }
        pipeline.begin { [updates] in updates.all.append($0) }
    }

    /// The scanner has these cards now.
    private func use(_ cards: [Card], isWhole: Bool) throws {
        pipeline.use(try CardIndex([.init(language: "en", cards: cards, prints: Data(), owners: [])]), isWhole: isWhole)
    }

    private func see(_ result: FrameResult, times: Int) async {
        for _ in 0..<times {
            await withCheckedContinuation { done in
                pipeline.queue.async { [pipeline] in
                    pipeline.decide(result, frame: Collector.frame, numberOnly: [:], setSizes: [98, 198])
                    DispatchQueue.main.async { done.resume() }
                }
            }
        }
    }

    /// The card is held up until the app has said what it can, and is then taken away.
    private func holdUp(_ result: FrameResult, frames: Int = 15) async -> ScanUpdate? {
        await see(result, times: frames)
        let last = updates.all.last
        await see(Collector.result([(other, 0.1)], printed: []), times: 5)
        return last
    }

    private func result(_ cards: [(Card, Float)], _ printed: [String], _ script: CardScript? = .simplified, same: [(Card, Float)] = []) -> FrameResult {
        var result = Collector.result(cards, printed: printed)
        result.script = script
        result.samePicture = same.map { Candidate(card: $0.0, similarity: $0.1) }
        return result
    }

    /// The only scan that was sent, without its id and time.
    private func sent() async throws -> NSDictionary {
        await phone.results.send()
        #expect(server.posts.count == 1 && server.faults.isEmpty)
        var scan = try #require(server.sentScans.first)
        #expect(server.sentScans.count == 1)
        #expect(scan.removeValue(forKey: "id") != nil && scan.removeValue(forKey: "at") != nil)
        return scan as NSDictionary
    }

    private func gaveUp(considered: [(String, Double)]?, numbers: [String]?, frames: Int = 15) -> NSDictionary {
        var scan: [String: Any] = ["revision": 1, "app": "1.0 (12)", "system": "26.5", "device": "iPhone18,1", "data": "vision2-crop1/2", "answer": "gave-up",
                                   "frames": frames, "truth": "unknown"]
        if let considered { scan["considered"] = considered.map { ["card": $0.0, "similarity": $0.1] as [String: Any] } }
        if let numbers { scan["numbers"] = numbers }
        return scan as NSDictionary
    }

    @Test func aKnownPictureSendsTheCardsThatHaveItAndTheNumber() async throws {
        try await phone.join()
        try use([english, other], isWhole: true)
        var seen = result([], ["7/24"], same: [(japanese, 0.91), (english, 0.88)])
        seen.foreign = true
        let shown = await holdUp(seen)
        #expect(shown?.foreign == .simplified && shown?.samePicture == [japanese, english])
        // Not that the picture was known, nor the language: there is no field for them.
        #expect(try await sent() == gaveUp(considered: [("ja/moss1-012", 0.91), ("en/moss1-034", 0.88)], numbers: ["7/24"]))
    }

    /// A blurred frame at the end, as when the card is taken away. It is saved and sent with the frame that says what the app said.
    /// One that is too little alike to be a card in view isn't counted either.
    @Test(arguments: [(Float(0.65), 15), (0.3, 12)]) func framesInWhichTooLittleWasReadDoNotTakeItsPlace(similarity: Float, frames: Int) async throws {
        try await phone.join()
        try use([english, other], isWhole: true)
        var seen = result([], ["7/24"], same: [(japanese, 0.91), (english, 0.88)])
        seen.foreign = true
        await see(seen, times: 12)
        #expect(await holdUp(result([(japanese, similarity)], [], nil), frames: 3)?.samePicture == [japanese, english])
        #expect(try await sent() == gaveUp(considered: [("ja/moss1-012", 0.91), ("en/moss1-034", 0.88)], numbers: ["7/24"], frames: frames))
    }

    @Test func soDoesOneWhoseTextCannotBeRead() async throws {
        try await phone.join()
        try use([english, other], isWhole: true)
        var seen = result([(japanese, 0.91), (other, 0.62)], ["7/98"], nil, same: [(japanese, 0.91)])
        seen.otherNumber = "7/98"
        let shown = await holdUp(seen)
        #expect(shown?.foreign == nil && shown?.samePicture == [japanese])
        #expect(try await sent() == gaveUp(considered: [("ja/moss1-012", 0.91), ("en/moss2-007", 0.62)], numbers: ["7/98"]))
    }

    @Test func aCardThatIsNotInKortopiaSendsWhatWasReadAndWhatItLooksLike() async throws {
        try await phone.join()
        try use([english, other], isWhole: true)
        let shown = await holdUp(result([(other, 0.65)], ["012/086"], .latin))
        #expect(shown?.unknownNumber == "012/086" && shown?.samePicture == [])
        #expect(try await sent() == gaveUp(considered: [("en/moss2-007", 0.65)], numbers: ["012/086"]))
    }

    @Test func inALanguageWithNoneLikeItItSendsOnlyTheNumber() async throws {
        try await phone.join()
        try use([english, other], isWhole: true)
        var seen = result([], ["7/24", "ピカチュウ"])
        seen.foreign = true
        let shown = await holdUp(seen)
        #expect(shown?.foreign == .simplified && shown?.samePicture == [])
        #expect(try await sent() == gaveUp(considered: nil, numbers: ["7/24"]))
    }

    @Test func whileCardsAreStillBeingFetchedNothingGivenUpOnIsSent() async throws {
        try await phone.join()
        try use([english], isWhole: false)
        var picture = result([], ["7/24"], same: [(japanese, 0.91)])
        picture.foreign = true
        _ = await holdUp(picture)
        _ = await holdUp(result([(other, 0.65)], ["012/086"], .latin))
        await phone.results.send()
        phone.log.flush()
        // They are saved for the owner of the phone all the same.
        let saved = SavedScan.read(try Data(contentsOf: phone.log.file))
        #expect(saved.map(\.answer) == [.gaveUp, .gaveUp] && saved.allSatisfy { $0.line.pile == nil })
        #expect(server.posts.isEmpty)

        // Nor afterwards, and what comes then is sent.
        try use([english, other], isWhole: true)
        _ = await holdUp(result([(other, 0.65)], ["012/086"], .latin))
        #expect(try await sent() == gaveUp(considered: [("en/moss2-007", 0.65)], numbers: ["012/086"]))
    }

    /// The last cards come while one is held up that was only compared with the others.
    @Test func whatCountsIsWhatTheCardWasComparedWith() async throws {
        try await phone.join()
        try use([english], isWhole: false)
        await see(result([(other, 0.65)], ["012/086"], .latin), times: 10)
        try use([english, other], isWhole: true)
        await see(Collector.result([(other, 0.1)], printed: []), times: 5)
        await phone.results.send()
        phone.log.flush()
        #expect(SavedScan.read(try Data(contentsOf: phone.log.file)).count == 1 && server.posts.isEmpty)
    }

    @Test func aCardThatIsFoundMeanwhileIsSentWithTheNumberOfCardsThereWere() async throws {
        try await phone.join()
        try use([english], isWhole: false)
        var found = Collector.result([(english, 0.9)], printed: ["34/98"])
        found.confirmed = english
        await see(found, times: 1)
        phone.log.confirmed(english.id, stamp: try #require(updates.all.last?.stamp))
        let scan = try await sent()
        #expect(scan["answer"] as? String == "card" && scan["truth"] as? String == "confirmed" && scan["data"] as? String == "vision2-crop1/1")
    }

    @Test func aReplayOfACardThatIsNotThereAnyMoreHasTheCardsWithItsPicture() async throws {
        try await phone.join()
        phone.confirmedScan(english)
        await phone.results.send()
        var seen = result([], ["7/24"], same: [(japanese, 0.91)])
        seen.foreign = true
        await phone.results.replay(with: ScanLog.data(3), while: { true }) { [seen, phone] _ in ScanLog.line(.none, seen, cards: 3, source: phone.source) }
        let replay = try #require(server.sentReplays.first)
        #expect(replay["answer"] as? String == "gave-up" && replay["numbers"] as? [String] == ["7/24"] && server.faults.isEmpty)
        #expect((replay["considered"] as? [[String: Any]])?.compactMap { $0["card"] as? String } == ["ja/moss1-012"])
    }
}
