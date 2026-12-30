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
        // There are no cards here. That is said, and forgotten.
        pipeline.load(cardData: .temporaryDirectory.appending(path: UUID().uuidString))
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
