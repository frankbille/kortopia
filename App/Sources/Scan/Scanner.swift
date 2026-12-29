import CardScanner
import CoreImage
import Observation
import SwiftUI

/// The camera and the recogniser behind the scan screen, and when they run.
@Observable
final class Scanner {
    let model: ScanModel
    var camera = Camera.State.stopped
    private(set) var torch = false
    /// The frame from the Mac that stands in for the camera picture.
    private(set) var frame: UIImage?

    /// The Scan tab is showing.
    var visible = true { didSet { update() } }
    /// A sheet is in front of the scanner.
    var covered = false { didSet { update() } }
    var phase = ScenePhase.active { didSet { update() } }

    @ObservationIgnored private var ended = false
    @ObservationIgnored let pipeline: ScanPipeline
    @ObservationIgnored private(set) var device: Camera?
    /// No camera and no recogniser: a launch argument says what to show.
    private let still = DebugLaunch.preview || DebugLaunch.screen != nil

    init(portfolio: Portfolio, log: ScanLog?) {
        let pipeline = ScanPipeline(log: log)
        self.pipeline = pipeline
        model = ScanModel(portfolio: portfolio, log: log) { pipeline.answered($0) }
        if still { camera = .running }
    }

    /// Starts the camera and loads the cards side by side.
    /// - Parameter ready: the phone has time for other things.
    func begin(ready: @escaping @MainActor @Sendable () -> Void) {
        guard !still, let cardData = Bundle.main.resourceURL?.appending(path: "CardData") else { return ready() }
        if DebugLaunch.frames == nil {
            device = Camera(queue: pipeline.queue, onFrame: { [pipeline] in pipeline.process($0) }, onState: { [weak self] state in
                Task { @MainActor in self?.camera = state }
            })
            device?.start()
        } else {
            camera = .running
        }
        pipeline.load(cardData: cardData) { [weak self] update in
            self?.receive(update)
        } done: { [weak self] in
            Self.logTime("cards ready")
            Task { @MainActor in
                ready()
                self?.feedFrames()
            }
        }
    }

    /// For good: the user is signed out.
    func end() {
        ended = true
        update()
    }

    private func receive(_ update: ScanUpdate) {
        let before = model.foundCount
        model.receive(update)
        if model.foundCount != before, case .found(let result) = model.state {
            Self.logTime("found \(result.card.id) \(result.card.name)")
            if DebugLaunch.add { model.add() }
        }
        #if DEBUG
        if case .choose(let cards) = update.event { Self.logTime("choose \(cards.map(\.id))") }
        #endif
    }

    func toggleTorch() {
        torch.toggle()
        device?.setTorch(torch)
    }

    private func update() {
        let watching = visible && phase != .background && !ended
        pipeline.active = watching && !covered
        if !watching, torch { toggleTorch() }
        if phase == .background || ended {
            device?.stop()
        } else if visible {
            device?.start()
        } else {
            // A quick look at the portfolio keeps the camera running, so that coming back is instant.
            device?.stop(after: 10)
        }
        UIApplication.shared.isIdleTimerDisabled = watching
    }

    private func feedFrames() {
        #if DEBUG
        guard let path = DebugLaunch.frames else { return }
        FrameFeeder.run(path: path, into: pipeline) { [weak self] in self?.frame = $0 }
        #endif
    }

    /// Milliseconds since the app's process started, to measure the launch.
    private nonisolated static func logTime(_ what: String) {
        #if DEBUG
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return }
        let start = info.kp_proc.p_un.__p_starttime
        let ms = (Date().timeIntervalSince1970 - Double(start.tv_sec) - Double(start.tv_usec) / 1e6) * 1000
        print("TIME \(what) \(Int(ms)) ms")
        fflush(stdout)
        #endif
    }
}
