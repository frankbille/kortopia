#if os(iOS)
import AVFoundation
import CoreImage

/// Back camera delivering upright 1080p frames on `queue`; late frames are dropped.
/// Frames are turned like the preview: portrait 1080x1920 on an iPhone, either way round on an iPad.
public final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    public enum State: Sendable, Equatable {
        case stopped, running
        /// Taken by the system (a call, another app); it comes back by itself.
        case interrupted
        /// The user has not allowed camera access.
        case denied
        /// There is no camera, as in the simulator.
        case unavailable
    }

    public let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "camera.session")
    private let queue: DispatchQueue
    private let onFrame: @Sendable (CIImage) -> Void
    private let onState: @Sendable (State) -> Void

    // Only touched on `sessionQueue`.
    private var device: AVCaptureDevice?
    private let output = AVCaptureVideoDataOutput()
    private var wanted = false
    private var torch = false
    private var angle: CGFloat = 90
    private var pendingStop = 0

    @MainActor private var coordinator: AVCaptureDevice.RotationCoordinator?
    @MainActor private var rotation: NSKeyValueObservation?
    @MainActor private weak var preview: AVCaptureVideoPreviewLayer?

    /// - Parameters:
    ///   - queue: where `onFrame` is called; it must be serial.
    ///   - onState: called on an internal queue.
    public init(queue: DispatchQueue, onFrame: @escaping @Sendable (CIImage) -> Void, onState: @escaping @Sendable (State) -> Void) {
        self.queue = queue
        self.onFrame = onFrame
        self.onState = onState
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(failed), name: AVCaptureSession.runtimeErrorNotification, object: session)
        center.addObserver(self, selector: #selector(interrupted), name: AVCaptureSession.wasInterruptedNotification, object: session)
        center.addObserver(self, selector: #selector(resumed), name: AVCaptureSession.interruptionEndedNotification, object: session)
    }

    /// Asks for permission if needed. Also cancels a delayed stop.
    public func start() {
        sessionQueue.async { [self] in
            wanted = true
            pendingStop += 1
            // Before asking for permission: without a camera there is nothing to allow.
            guard Self.camera() != nil else { return onState(.unavailable) }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: run()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [self] ok in
                    sessionQueue.async { [self] in
                        if !ok { onState(.denied) } else if wanted { run() }
                    }
                }
            default: onState(.denied)
            }
        }
    }

    /// With a delay, a quick switch away and back keeps the camera running.
    public func stop(after seconds: Double = 0) {
        sessionQueue.async { [self] in
            pendingStop += 1
            let mine = pendingStop
            let stop: @Sendable () -> Void = { [self] in
                guard mine == pendingStop else { return }
                wanted = false
                guard device != nil else { return }
                if session.isRunning {
                    applyTorch(false)
                    session.stopRunning()
                }
                onState(.stopped)
            }
            if seconds > 0 { sessionQueue.asyncAfter(deadline: .now() + seconds, execute: stop) } else { stop() }
        }
    }

    /// Only lit while the camera runs, and stays as set across stops and starts.
    public func setTorch(_ on: Bool) {
        sessionQueue.async { [self] in
            torch = on
            applyTorch(on)
        }
    }

    private func applyTorch(_ on: Bool) {
        guard let device, device.hasTorch, session.isRunning, (try? device.lockForConfiguration()) != nil else { return }
        if device.isTorchModeSupported(on ? .on : .off) { device.torchMode = on ? .on : .off }
        device.unlockForConfiguration()
    }

    private func run() {
        if device == nil { configure() }
        guard device != nil else { return onState(.unavailable) }
        if !session.isRunning { session.startRunning() }
        applyTorch(torch)
        if session.isRunning { onState(.running) }
    }

    private static func camera() -> AVCaptureDevice? {
        // One plain camera: starts faster than the multi-lens virtual cameras.
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private func configure() {
        guard let camera = Self.camera(), let input = try? AVCaptureDeviceInput(device: camera) else { return }
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080
        guard session.canAddInput(input), session.canAddOutput(output) else { return session.commitConfiguration() }
        session.addInput(input)
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        if session.isMultitaskingCameraAccessSupported { session.isMultitaskingCameraAccessEnabled = true }
        rotateOutput()
        session.commitConfiguration()

        if (try? camera.lockForConfiguration()) != nil {
            if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
            if camera.isAutoFocusRangeRestrictionSupported { camera.autoFocusRangeRestriction = .near }
            camera.videoZoomFactor = min(zoom(for: camera), camera.activeFormat.videoMaxZoomFactor)
            camera.unlockForConfiguration()
        }
        device = camera
        // The preview only has a connection now.
        DispatchQueue.main.async { [self] in rotate() }
    }

    /// The lens can't focus closer than its minimum distance, so zoom until a card there fills the guide.
    private func zoom(for camera: AVCaptureDevice) -> CGFloat {
        let nearest = CGFloat(camera.minimumFocusDistance)
        guard nearest > 0 else { return 1 }
        let halfLong = tan(CGFloat(camera.activeFormat.videoFieldOfView) * .pi / 360)
        let widthAtNearest = 2 * nearest * halfLong * 9 / 16
        let guideShare = CardGeometry.guide(in: CGSize(width: 1080, height: 1920)).width / 1080
        return max(1, widthAtNearest * guideShare / 63)
    }

    // MARK: Rotation

    @MainActor func attach(_ layer: AVCaptureVideoPreviewLayer) {
        preview = layer
        guard let device = Self.camera() else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        self.coordinator = coordinator
        // The preview angle follows the interface, not how the phone is held, so frames match the screen.
        rotation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.rotate() }
        }
    }

    @MainActor private func rotate() {
        guard let angle = coordinator?.videoRotationAngleForHorizonLevelPreview else { return }
        if let c = preview?.connection, c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
        sessionQueue.async { [self] in
            self.angle = angle
            rotateOutput()
        }
    }

    private func rotateOutput() {
        if let c = output.connection(with: .video), c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
    }

    // MARK: Notifications and frames

    @objc private func failed(_ note: Notification) {
        sessionQueue.asyncAfter(deadline: .now() + 0.5) { [self] in if wanted { run() } }
    }

    @objc private func interrupted(_ note: Notification) {
        sessionQueue.async { [self] in if wanted { onState(.interrupted) } }
    }

    @objc private func resumed(_ note: Notification) {
        sessionQueue.async { [self] in if wanted { run() } }
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let pixels = CMSampleBufferGetImageBuffer(buffer) { onFrame(CIImage(cvPixelBuffer: pixels)) }
    }
}
#endif
