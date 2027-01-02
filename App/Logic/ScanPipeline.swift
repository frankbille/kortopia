import CardScanner
import CoreImage
import Foundation
import os

/// What one frame changed.
nonisolated struct ScanUpdate: Sendable, Equatable {
    var event = ScanTracker.Event.none
    /// A card is in view.
    var present = false
    /// The card in view is not one that has been reported.
    var other = false
    /// A number read from a set that isn't there.
    var unknownNumber: String?
    /// What the card is written with, when none like it is there in such a language.
    var foreign: CardScript?
    /// Cards with the same picture as one that isn't there, the best first. Without `foreign` its text couldn't be read.
    var samePicture: [Card] = []
    /// Names the saved frame, for `accept` and `choose`.
    var stamp: String?
    // For `accept` and `choose`: cards the scanner considered, the best first, without the one it accepted.
    var alike: [Card] = []
    /// The question came with no number read and no card reported before it: it is about the card in view
    /// alone, and the app may answer it itself, e.g. in a trade with the card that is held.
    var questionStandsAlone = false
    /// The scanner doesn't work, and why.
    var failure: String?
}

/// Where the preview is shown and which part of it nothing covers.
nonisolated struct GuideArea: Sendable, Equatable {
    var view: CGSize
    var clear: CGRect

    func guide(in frame: CGSize) -> CGRect { CardGeometry.guide(in: frame, view: view, clear: clear) }
}

/// Camera frames in, updates out. Everything slow happens on `queue`.
nonisolated final class ScanPipeline: @unchecked Sendable {
    /// Also the queue the camera delivers on.
    let queue = DispatchQueue(label: "recognise", qos: .userInitiated)

    private let log: ScanLog?
    private let settings = OSAllocatedUnfairLock(initialState: (active: true, area: GuideArea?.none))

    // Only touched on `queue`.
    private var deliver: (@MainActor @Sendable (ScanUpdate) -> Void)?
    private var recognizer = CardRecognizer()
    /// It has all the cards there are: no language is still being fetched.
    private var isWhole = false
    /// Why there are no cards.
    private var failure: String?
    private var tracker = ScanTracker()
    /// The latest frame with a card in view that shows what the app says about it, what it showed, and whether that was compared with all the cards there are.
    private var lastSeen: (frame: CIImage, result: FrameResult, isWhole: Bool)?
    private var errors = 0
    /// The user is asked which card it is. No frames are recognised meanwhile: a card recognised while the choices are shown
    /// would count as reported, and never be reported again.
    private(set) var asking = false
    /// The tracker as it was before the latest card or choices it reported.
    private var unreported = ScanTracker()

    init(log: ScanLog? = nil) { self.log = log }

    /// Off while the scanner isn't what the user sees. Takes effect at once, also for the frame that is being looked at.
    var active: Bool {
        get { settings.withLock { $0.active } }
        set { settings.withLock { $0.active = newValue } }
    }

    var area: GuideArea? {
        get { settings.withLock { $0.area } }
        set { settings.withLock { $0.area = newValue } }
    }

    /// The slow part, begun before there is anybody to deliver to.
    /// - Parameter index: makes what `use` takes, or nil when there are no cards yet. They come with `use` then.
    func load(_ index: @escaping @Sendable () throws -> (index: CardIndex, isWhole: Bool)?) {
        queue.async { [self] in
            do {
                if let (index, isWhole) = try index() { (recognizer, self.isWhole) = (recognizer.with(index), isWhole) }
            } catch {
                failure = error.localizedDescription
            }
            recognizer.warmUp()
        }
    }

    /// Goes on with other cards, between two frames. What has been seen of the card in view still counts.
    /// - Parameter isWhole: no language is still being fetched.
    func use(_ index: CardIndex, isWhole: Bool) {
        queue.async { [self] in (recognizer, self.isWhole) = (recognizer.with(index), isWhole) }
    }

    /// After `load`.
    /// - Parameters:
    ///   - deliver: gets the updates, on the main actor.
    ///   - done: called when the cards are loaded and frames are no longer dropped, or can't be loaded.
    func begin(deliver: @escaping @MainActor @Sendable (ScanUpdate) -> Void, done: @escaping @Sendable () -> Void = {}) {
        queue.async { [self] in
            self.deliver = deliver
            if let failure { send(ScanUpdate(failure: failure)) }
            done()
        }
    }

    /// Call on `queue`. Without a guide, the one of `area` is used. Frames that come before there are any cards are dropped.
    func process(_ frame: CIImage, guide: CGRect? = nil) {
        dispatchPrecondition(condition: .onQueue(queue))
        let (active, area) = settings.withLock { $0 }
        guard active, !asking, deliver != nil, let index = recognizer.index,
              let guide = guide ?? area?.guide(in: frame.extent.size) else { return }
        let result: FrameResult
        do {
            result = try recognizer.recognize(frame: frame, guide: guide, script: tracker.script)
            errors = 0
        } catch {
            errors += 1
            if errors == 10 { send(ScanUpdate(failure: error.localizedDescription)) }
            return
        }
        // Something covered the scanner meanwhile: the frame counts for nothing, so the card can still be reported afterwards.
        guard self.active else { return }
        decide(result, frame: frame, numberOnly: index.numberOnly, setSizes: index.setSizes)
    }

    /// What a recognised frame adds to those before it. Call on `queue`.
    func decide(_ result: FrameResult, frame: CIImage, numberOnly: [String: Card], setSizes: Set<Int>) {
        let before = tracker
        let event = tracker.feed(result, numberOnly: numberOnly, setSizes: setSizes, now: CardRecognizer.now())
        let unknown = tracker.unknownNumber(setSizes: setSizes)
        var update = ScanUpdate(event: event, present: tracker.present, unknownNumber: unknown, foreign: tracker.foreign,
                                samePicture: tracker.samePicture)
        update.other = tracker.present && (tracker.undecided || tracker.showsOther || tracker.numbersSeen.values.contains { $0 >= 2 })
        // While the app says that the picture is known, a frame that doesn't show it, as a blurred one, doesn't say why.
        if tracker.present, tracker.samePicture.isEmpty || !result.samePicture.isEmpty { lastSeen = (frame, result, isWhole) }
        let count = recognizer.index?.cards.count ?? 0

        switch event {
        case .accept(let card, let how):
            unreported = before
            update.stamp = ScanLog.stamp()
            update.alike = Self.alike(result, without: card.id)
            log?.scan(card, how: how, ms: tracker.lastAttempt.ms + result.totalMs, frames: tracker.lastAttempt.frames,
                      result: result, cards: count, stamp: update.stamp!, frame: frame)
        case .choose(let cards):
            unreported = before
            asking = true
            update.stamp = ScanLog.stamp()
            update.alike = Self.alike(result, first: cards)
            update.questionStandsAlone = tracker.questionStandsAlone
            log?.choose(cards, frames: tracker.lastAttempt.frames, result: result, cards: count, stamp: update.stamp!, frame: frame)
        case .abandoned:
            if let lastSeen {
                log?.abandoned(frames: tracker.lastAttempt.frames, result: lastSeen.result, cards: count, isWhole: lastSeen.isWhole, stamp: ScanLog.stamp(),
                               frame: lastSeen.frame)
            }
        case .none:
            break
        }
        send(update)
    }

    /// The cards the user most likely means, if the answer is another than the one given.
    private static func alike(_ result: FrameResult, first: [Card] = [], without: String? = nil) -> [Card] {
        var seen = Set(without.map { [$0] } ?? [])
        let cards = first + result.candidates.map(\.card) + result.sharing + result.otherLanguages
        return Array(cards.filter { seen.insert($0.id).inserted }.prefix(12))
    }

    /// What it compares with, as the log has it. Nil without any cards.
    func data() async -> String? {
        await withCheckedContinuation { done in queue.async { [self] in done.resume(returning: recognizer.index.map { ScanLog.data($0.cards.count) }) } }
    }

    /// What the scanner answers now for a saved frame, as a line of the log. Nil if it can't say, and while it scans, which never waits for this.
    func replay(_ frame: URL, source: ScanSource) async -> ScanLogLine? {
        await withCheckedContinuation { done in
            queue.async { [self] in
                let line: ScanLogLine? = autoreleasepool {
                    guard !active, let index = recognizer.index, let image = CIImage(contentsOf: frame),
                          let answer = try? recognizer.replay(image) else { return nil }
                    return ScanLog.line(answer.event, answer.result, cards: index.cards.count, source: source)
                }
                done.resume(returning: line)
            }
        }
    }

    /// The user answered which card it is, or left the question: nil.
    func answered(_ card: Card?) {
        queue.async { [self] in
            if let card { tracker.picked(card) }
            asking = false
        }
    }

    /// What was reported last came too late to be shown: its frame counts for nothing, so that the card can still be reported.
    func takeBack() {
        queue.async { [self] in
            tracker = unreported
            asking = false
        }
    }

    /// Forgets what was reported, so that the card in view is reported again.
    func restart() {
        queue.async { [self] in
            tracker = ScanTracker()
            unreported = tracker
            lastSeen = nil
            asking = false
        }
    }

    private func send(_ update: ScanUpdate) {
        // In order, which tasks don't promise.
        DispatchQueue.main.async { [deliver] in MainActor.assumeIsolated { deliver?(update) } }
    }
}
