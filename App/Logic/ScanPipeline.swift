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
    /// Names the saved frame, for `accept` and `choose`.
    var stamp: String?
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
    private let deliver: @MainActor @Sendable (ScanUpdate) -> Void
    private let settings = OSAllocatedUnfairLock(initialState: (active: true, area: GuideArea?.none))

    // Only touched on `queue`.
    private var recognizer: CardRecognizer?
    private var tracker = ScanTracker()
    private var lastSeen: CIImage?
    private var errors = 0

    init(log: ScanLog?, deliver: @escaping @MainActor @Sendable (ScanUpdate) -> Void) {
        self.log = log
        self.deliver = deliver
    }

    /// Off while the scanner isn't what the user sees. Takes effect with the next frame.
    var active: Bool {
        get { settings.withLock { $0.active } }
        set { settings.withLock { $0.active = newValue } }
    }

    var area: GuideArea? {
        get { settings.withLock { $0.area } }
        set { settings.withLock { $0.area = newValue } }
    }

    func load(cardData: URL, done: @escaping @Sendable () -> Void = {}) {
        queue.async { [self] in
            do {
                let recognizer = CardRecognizer(index: try CardIndex(directory: cardData))
                recognizer.warmUp()
                self.recognizer = recognizer
                done()
            } catch {
                send(ScanUpdate(failure: "\(error)"))
            }
        }
    }

    /// Call on `queue`. Without a guide, the one of `area` is used. Frames that come before the cards are loaded are dropped.
    func process(_ frame: CIImage, guide: CGRect? = nil) {
        dispatchPrecondition(condition: .onQueue(queue))
        let (active, area) = settings.withLock { $0 }
        guard active, let recognizer, let index = recognizer.index,
              let guide = guide ?? area?.guide(in: frame.extent.size) else { return }
        let result: FrameResult
        do {
            result = try recognizer.recognize(frame: frame, guide: guide)
            errors = 0
        } catch {
            errors += 1
            if errors == 10 { send(ScanUpdate(failure: "\(error)")) }
            return
        }
        let event = tracker.feed(result, numberOnly: index.numberOnly, now: CardRecognizer.now())
        let unknown = tracker.unknownNumber(setSizes: index.setSizes)
        var update = ScanUpdate(event: event, present: tracker.present, unknownNumber: unknown)
        update.other = tracker.present && (tracker.undecided || tracker.showsOther || tracker.numbersSeen.values.contains { $0 >= 2 })
        if tracker.present { lastSeen = frame }

        switch event {
        case .accept(let card, let how):
            update.stamp = ScanLog.stamp()
            log?.scan(card, how: how, ms: tracker.lastAttempt.ms + result.totalMs, frames: tracker.lastAttempt.frames,
                      similarity: result.candidates.first?.similarity ?? 0, margin: result.margin, stamp: update.stamp!, frame: frame)
        case .choose(let cards):
            update.stamp = ScanLog.stamp()
            log?.choose(cards, stamp: update.stamp!, frame: frame)
        case .abandoned:
            if let lastSeen { log?.abandoned(stamp: ScanLog.stamp(), frame: lastSeen) }
        case .none:
            break
        }
        send(update)
    }

    /// The user answered which card it is.
    func picked(_ card: Card) {
        queue.async { [self] in tracker.picked(card) }
    }

    private func send(_ update: ScanUpdate) {
        // In order, which tasks don't promise.
        DispatchQueue.main.async { [deliver] in MainActor.assumeIsolated { deliver(update) } }
    }
}
