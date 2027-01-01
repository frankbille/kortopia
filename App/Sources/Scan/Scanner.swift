import CardScanner
import CoreImage
import KortopiaKit
import Observation
import SwiftUI

/// The camera and the cards, which take the longest to get ready. Both are begun side by side, before anything else is opened, so that nothing
/// that is added to the app makes scanning wait.
final class ScannerStart {
    /// No camera and no recogniser: a launch argument says what to show.
    static let still = DebugLaunch.preview || DebugLaunch.screen != nil

    let log: ScanLog?
    let pipeline: ScanPipeline
    private(set) var device: Camera?
    fileprivate var camera = Camera.State.stopped { didSet { changed(camera) } }
    fileprivate var changed: (Camera.State) -> Void = { _ in }

    init(log: ScanLog? = nil) {
        self.log = log
        let pipeline = ScanPipeline(log: log)
        self.pipeline = pipeline
        guard !Self.still else {
            camera = .running
            return
        }
        if DebugLaunch.frames == nil, DebugLaunch.seen == nil {
            device = Camera(queue: pipeline.queue, onFrame: { pipeline.process($0) }, onState: { [weak self] state in
                Task { @MainActor in self?.camera = state }
            })
            device?.start()
        } else {
            camera = .running
        }
    }

    /// With the cards that are on the phone.
    func load(_ catalog: Catalog, _ store: FingerprintStore?) {
        guard !Self.still else { return }
        pipeline.load { try store.flatMap { try KnownCards.scannerIndex($0, catalog) } }
    }
}

/// The camera and the recogniser behind the scan screen, and when they run.
@Observable
final class Scanner {
    let model: ScanModel
    var camera = Camera.State.stopped { didSet { look() } }
    /// Nothing is scanned, and the camera has stopped or can't run: a time for what would be in the way otherwise.
    @ObservationIgnored private(set) var resting = false
    @ObservationIgnored var rests: () -> Void = {}
    private(set) var torch = false
    /// The frame from the Mac that stands in for the camera picture.
    private(set) var frame: UIImage?

    /// The Scan tab is showing.
    var visible = true {
        didSet {
            // The camera needn't wait until the screen is back. If something is in front of it after all, `CoverWatcher` says so right away.
            if visible, !oldValue { cover = .leaving } else { update() }
        }
    }
    /// What is in front of the scan screen, whatever it is.
    var cover = ScannerUse.Cover.none { didSet { update() } }
    /// A list is in front of the camera, within the scan screen.
    var reading = false { didSet { update() } }
    var phase = ScenePhase.active {
        didSet {
            switch phase {
            case .active: app = .active
            case .background: app = .background
            default: if app == .active { app = .inactive } else if app == .background { app = .returning }
            }
            update()
        }
    }
    @ObservationIgnored private var app = ScannerUse.App.active

    @ObservationIgnored private var ended = false
    @ObservationIgnored private let start: ScannerStart
    var pipeline: ScanPipeline { start.pipeline }
    var device: Camera? { start.device }

    init(portfolio: Portfolio, known: KnownCards, start: ScannerStart) {
        self.start = start
        let pipeline = start.pipeline
        model = ScanModel(portfolio: portfolio, known: known, log: start.log, answered: { pipeline.answered($0) }, restart: { pipeline.restart() })
        camera = start.camera
        start.changed = { [weak self] in self?.camera = $0 }
    }

    /// - Parameter ready: the phone has time for other things.
    func begin(ready: @escaping @MainActor @Sendable () -> Void) {
        if ScannerStart.still { return ready() }
        pipeline.begin { [weak self] update in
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
        guard model.receive(update) else { return pipeline.takeBack() }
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

    /// What the camera was last asked. It is started at launch.
    @ObservationIgnored private var cameraUse = ScannerUse.Camera.on

    /// Something else wants the camera, which may still be running for a moment after the scanner was left. It comes back as usual.
    func letGoOfCamera() {
        if cameraUse != .on { device?.stop() }
    }

    private func update() {
        // Signed out is like being away for good, whatever happens on the screen meanwhile.
        let app = ended ? .background : app
        let use = ScannerUse(visible: visible, cover: reading ? .covered : cover, app: app)
        if use.scans, !pipeline.active { model.trade.scansAgain() }
        pipeline.active = use.scans
        defer { look() }
        if !use.keepsTorch, torch { toggleTorch() }
        UIApplication.shared.isIdleTimerDisabled = visible && app != .background
        // Only when it changes: asking to stop again would begin the delay anew.
        guard use.camera != cameraUse else { return }
        cameraUse = use.camera
        switch use.camera {
        case .on: device?.start()
        case .offSoon: device?.stop(after: ScannerUse.delay)
        case .off: device?.stop()
        }
        #if DEBUG
        // There is no camera to stop then, but what happens when it has stopped is to happen.
        if DebugLaunch.seen != nil { camera = use.camera == .on ? .running : .stopped }
        #endif
    }

    private func look() {
        let now = !pipeline.active && camera != .running
        guard now != resting else { return }
        resting = now
        if now { rests() }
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
