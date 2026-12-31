import CardScanner
import CoreImage
import Foundation
import Testing
@testable import AppLogic

/// Without the recogniser: what it says about each frame is made up.
struct ScanPipelineTests {
    private final class Updates { var all: [ScanUpdate] = [] }

    private let pipeline = ScanPipeline()
    private let updates = Updates()
    private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee")

    init() {
        // There are no cards yet.
        pipeline.load { nil }
        pipeline.begin { [updates] in updates.all.append($0) }
    }

    /// What is reported about a frame that shows this card with its number.
    private func see(_ card: Card) async -> ScanTracker.Event? {
        await report(FrameResult(candidates: [Candidate(card: card, similarity: 0.9)], confirmed: card))
    }

    private func report(_ result: FrameResult) async -> ScanTracker.Event? {
        await onQueue()
        updates.all = []
        await onQueue { $0.decide(result, frame: CIImage(color: .gray), numberOnly: [:], setSizes: []) }
        return updates.all.first?.event
    }

    /// Waits until the pipeline has done this, and has delivered.
    private func onQueue(_ work: @escaping @Sendable (ScanPipeline) -> Void = { _ in }) async {
        await withCheckedContinuation { done in
            pipeline.queue.async { [pipeline] in
                work(pipeline)
                DispatchQueue.main.async { done.resume() }
            }
        }
    }

    @Test func aCardIsReportedOnce() async {
        #expect(await see(pineco) == .accept(pineco, how: .number))
        #expect(await see(pineco) == ScanTracker.Event.none)
        #expect(await see(eevee) == .accept(eevee, how: .number))
    }

    @Test func aCardThatWasNotShownIsReportedAgain() async {
        _ = await see(pineco)
        _ = await see(eevee)
        pipeline.takeBack()
        // The one that is shown isn't new.
        #expect(await see(pineco) == ScanTracker.Event.none)
        #expect(await see(eevee) == .accept(eevee, how: .number))
    }

    @Test func theCardInViewIsReportedAgainAfterARestart() async {
        _ = await see(pineco)
        pipeline.restart()
        #expect(await see(pineco) == .accept(pineco, how: .number))
        let twin = card("sv08.5-075", name: "Eevee")
        let both = FrameResult(candidates: [Candidate(card: eevee, similarity: 0.9), Candidate(card: twin, similarity: 0.9)], confirmed: eevee)
        _ = await report(both)
        pipeline.restart()
        await onQueue()
        #expect(!pipeline.asking)
    }

    @Test func choicesThatWereNotShownAreAskedAgain() async {
        let twin = card("sv08.5-075", name: "Eevee")
        let both = FrameResult(candidates: [Candidate(card: eevee, similarity: 0.9), Candidate(card: twin, similarity: 0.9)], confirmed: eevee)
        _ = await see(pineco)
        #expect(await report(both) == .choose([eevee, twin]))
        #expect(pipeline.asking)
        pipeline.takeBack()
        await onQueue()
        #expect(!pipeline.asking)
        #expect(await report(both) == .choose([eevee, twin]))
    }
}

/// What is saved of a frame, and the cards that come with what is reported.
struct ScanPipelineLogTests {
    private final class Updates { var all: [ScanUpdate] = [] }

    private let directory = FileManager.default.temporaryDirectory.appending(path: "ScanPipelineLogTests-\(UUID().uuidString)")
    private let log: ScanLog
    private let pipeline: ScanPipeline
    private let updates = Updates()
    private let eevee = card("sv08.5-074", name: "Eevee"), twin = card("sv08.5-075", name: "Eevee"), pineco = card()
    private let japanese = card("SV8a-074", name: "Eevee", language: "ja")

    init() {
        log = ScanLog(directory: directory, source: ScanSource(app: "1.0 (1)", system: "26.5", device: "iPhone18,1"))
        pipeline = ScanPipeline(log: log)
        pipeline.load { nil }
        pipeline.begin { [updates] in updates.all.append($0) }
    }

    private func report(_ result: FrameResult, times: Int = 1) async {
        for _ in 0..<times {
            await withCheckedContinuation { done in
                pipeline.queue.async { [pipeline] in
                    pipeline.decide(result, frame: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)), numberOnly: [:], setSizes: [])
                    DispatchQueue.main.async { done.resume() }
                }
            }
        }
    }

    private func scans() throws -> [SavedScan] {
        log.flush()
        return SavedScan.read(try Data(contentsOf: directory.appending(path: "log.jsonl")))
    }

    private func looks(_ cards: [(Card, Float)], printed: [String] = [], confirmed: Card? = nil) -> FrameResult {
        FrameResult(candidates: cards.map { Candidate(card: $0.0, similarity: $0.1) }, printed: printed, confirmed: confirmed)
    }

    @Test func anAcceptedCard() async throws {
        // With a number of its own, so that no other card is its twin.
        let eevee = Card(id: eevee.id, name: "Eevee", number: "074", setID: "sv08.5", setName: "Prismatic Evolutions", official: 131, printed: "74/131")
        var result = looks([(eevee, 0.9), (pineco, 0.5)], printed: ["74/131"], confirmed: eevee)
        result.sharing = [twin]
        result.otherLanguages = [japanese, pineco]
        await report(result)
        let update = try #require(updates.all.last)
        #expect(update.alike == [pineco, twin, japanese])
        let line = try #require(try scans().first).line
        #expect(line.frame == update.stamp && line.event == .scan && line.how == "number" && line.similarity == 0.9)
        #expect(line.considered == [.init(card: "sv08.5-074", similarity: 0.9), .init(card: "sv01-001", similarity: 0.5)])
        #expect(line.numbers == ["74/131"] && line.stamped == nil && line.data == "\(CardRecognizer.method)/0")
        #expect(line.app == "1.0 (1)" && line.system == "26.5" && line.device == "iPhone18,1")
    }

    @Test func theCardsAskedAboutComeFirst() async throws {
        await report(looks([(eevee, 0.9), (twin, 0.9), (pineco, 0.5)], confirmed: eevee))
        let update = try #require(updates.all.last)
        #expect(update.event == .choose([eevee, twin]))
        #expect(update.alike == [eevee, twin, pineco])
        let scan = try #require(try scans().first)
        #expect(scan.answer == .asked([eevee.id, twin.id]) && scan.line.considered?.count == 3 && scan.line.numbers == nil)
    }

    @Test func aQuestionKeepsHowManyFramesItTook() async throws {
        let twins = looks([(eevee, 0.9), (twin, 0.9)])
        await report(twins, times: 15)
        let scan = try #require(try scans().first)
        #expect(scan.answer == .asked([eevee.id, twin.id]) && scan.line.frames == 12)
    }

    @Test func noMoreThanTwelveCards() async throws {
        let many = (1...30).map { (card("sv01-\(100 + $0)"), Float(0.89) - Float($0) / 100) }
        await report(looks([(eevee, 0.95)] + many, confirmed: eevee))
        #expect(updates.all.last?.alike == many.prefix(12).map(\.0))
        #expect(try scans().first?.line.considered?.count == 31)
    }

    @Test func aCardThatIsNotKnownComesWithThoseThatHaveItsPicture() async throws {
        var result = looks([], printed: ["7/9"])
        (result.foreign, result.script, result.samePicture) = (true, .simplified, [Candidate(card: japanese, similarity: 0.9)])
        await report(result, times: 2)
        #expect(updates.all.last?.foreign == .simplified && updates.all.last?.samePicture == [japanese])
    }

    @Test func aCardGivenUpOnKeepsWhatItsLastFrameShowed() async throws {
        await report(looks([(eevee, 0.65)], printed: ["7/9"]), times: ScanTracker.Event.framesToGiveUp)
        await report(looks([(pineco, 0.1)]), times: 5)
        let scan = try #require(try scans().first)
        #expect(scan.answer == .gaveUp && scan.line.numbers == ["7/9"] && scan.line.frames == ScanTracker.Event.framesToGiveUp)
        #expect(scan.line.considered == [.init(card: "sv08.5-074", similarity: 0.65)])
        #expect(updates.all.last?.alike == [])
    }
}

private extension ScanTracker.Event {
    /// More than the tracker needs to see of a card before it says that it gave up.
    static let framesToGiveUp = 10
}
