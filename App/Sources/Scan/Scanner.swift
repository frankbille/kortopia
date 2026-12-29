import CardScanner
import CoreImage
import Observation
import SwiftUI

/// The camera and the recogniser behind the scan screen, and when they run.
@Observable
final class Scanner {
    let model: ScanModel
    @ObservationIgnored private let cardList: CardList
    var camera = Camera.State.stopped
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

    @ObservationIgnored let pipeline: ScanPipeline
    @ObservationIgnored private(set) var device: Camera?
    /// No camera and no recogniser: a launch argument says what to show.
    private let still = DebugLaunch.preview || DebugLaunch.screen != nil

    init(portfolio: Portfolio, log: ScanLog?, cardList: CardList) {
        self.cardList = cardList
        let pipeline = ScanPipeline(log: log)
        self.pipeline = pipeline
        model = ScanModel(portfolio: portfolio, log: log) { pipeline.answered($0) }
        if still { camera = .running }
    }

    /// Starts the camera and loads the cards side by side.
    func begin() {
        guard let cardData = Bundle.main.resourceURL?.appending(path: "CardData") else { return cardList.loaded(nil) }
        if still { return loadListOnly(cardData) }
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
        } loaded: { [cardList] sets in
            Task { @MainActor in cardList.loaded(sets) }
        } done: { [weak self] in
            Self.logTime("cards ready")
            Task { @MainActor in self?.feedFrames() }
        }
    }

    /// Without a recogniser, the other screens still want the card list.
    private func loadListOnly(_ cardData: URL) {
        guard DebugLaunch.screen != "set-unknown" else { return cardList.loaded(nil) }
        Task.detached(priority: .userInitiated) { [cardList] in
            let sets = try? CardIndex(directory: cardData).sets
            await cardList.loaded(sets)
        }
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

    private func update() {
        let use = ScannerUse(visible: visible, cover: cover, app: app)
        pipeline.active = use.scans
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
