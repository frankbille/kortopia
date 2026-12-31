import AVFoundation
import UIKit

/// The back camera reading codes, on a queue of its own. Not the scanner's camera, which looks for cards and must stay quick.
nonisolated final class LabelCamera: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    enum State: Sendable { case starting, running, denied, unavailable }

    struct Code: Sendable {
        let text: String
        let isShopCode, isTwoDimensional: Bool
    }

    private static let twoDimensional: [AVMetadataObject.ObjectType] = [.qr, .microQR, .dataMatrix, .aztec, .pdf417]
    private static let bars: [AVMetadataObject.ObjectType] = [.code128, .code39, .code39Mod43, .code93, .codabar, .itf14, .interleaved2of5]
    private static let shop: [AVMetadataObject.ObjectType] = [.ean13, .ean8, .upce]

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "label.camera")
    private let onState: @Sendable (State) -> Void
    private let onCodes: @Sendable ([Code]) -> Void

    // Only touched on `queue`.
    private let output = AVCaptureMetadataOutput()
    private var device: AVCaptureDevice?
    private var wanted = false
    private var torch = false

    static func camera() -> AVCaptureDevice? { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) }

    init(onState: @escaping @Sendable (State) -> Void, onCodes: @escaping @Sendable ([Code]) -> Void) {
        (self.onState, self.onCodes) = (onState, onCodes)
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(again), name: AVCaptureSession.runtimeErrorNotification, object: session)
        center.addObserver(self, selector: #selector(again), name: AVCaptureSession.interruptionEndedNotification, object: session)
    }

    /// Asks for permission if needed.
    func start() {
        queue.async { [self] in
            wanted = true
            guard Self.camera() != nil else { return onState(.unavailable) }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: run()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [self] ok in
                    queue.async { [self] in
                        if !ok { onState(.denied) } else if wanted { run() }
                    }
                }
            default: onState(.denied)
            }
        }
    }

    func stop() {
        queue.async { [self] in
            wanted = false
            torch = false
            guard session.isRunning else { return }
            applyTorch()
            session.stopRunning()
        }
    }

    func setTorch(_ on: Bool) {
        queue.async { [self] in
            torch = on
            applyTorch()
        }
    }

    /// Codes outside this part of the picture aren't read.
    func look(at area: CGRect) {
        queue.async { [self] in output.rectOfInterest = area }
    }

    private func applyTorch() {
        guard let device, device.hasTorch, session.isRunning, (try? device.lockForConfiguration()) != nil else { return }
        if device.isTorchModeSupported(torch ? .on : .off) { device.torchMode = torch ? .on : .off }
        device.unlockForConfiguration()
    }

    private func run() {
        if device == nil { configure() }
        guard device != nil else { return onState(.unavailable) }
        if !session.isRunning { session.startRunning() }
        applyTorch()
        if session.isRunning { onState(.running) }
    }

    private func configure() {
        guard let camera = Self.camera(), let input = try? AVCaptureDeviceInput(device: camera) else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { return }
        session.addInput(input)
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: queue)
        // Only after the output has a camera are there any to choose from.
        output.metadataObjectTypes = (Self.twoDimensional + Self.bars + Self.shop).filter(output.availableMetadataObjectTypes.contains)
        if session.isMultitaskingCameraAccessSupported { session.isMultitaskingCameraAccessEnabled = true }
        if (try? camera.lockForConfiguration()) != nil {
            if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
            if camera.isAutoFocusRangeRestrictionSupported { camera.autoFocusRangeRestriction = .near }
            camera.videoZoomFactor = min(Self.zoom(for: camera), camera.activeFormat.videoMaxZoomFactor)
            camera.unlockForConfiguration()
        }
        device = camera
    }

    /// The lens can't focus closer than its minimum distance, so zoom until a label held there is large enough for a small code on it.
    private static func zoom(for camera: AVCaptureDevice) -> CGFloat {
        let nearest = CGFloat(camera.minimumFocusDistance)
        guard nearest > 0 else { return 1 }
        let widthAtNearest = 2 * nearest * tan(CGFloat(camera.activeFormat.videoFieldOfView) * .pi / 360) * 9 / 16
        // 50 mm across the frame, which is most of the picture's width.
        return min(4, max(1, widthAtNearest * 0.8 / 50))
    }

    @objc private func again(_ note: Notification) {
        queue.asyncAfter(deadline: .now() + 0.5) { [self] in if wanted { run() } }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        let codes = objects.compactMap { object -> Code? in
            guard let code = object as? AVMetadataMachineReadableCodeObject, let text = code.stringValue else { return nil }
            return Code(text: text, isShopCode: Self.shop.contains(code.type), isTwoDimensional: Self.twoDimensional.contains(code.type))
        }
        if !codes.isEmpty { onCodes(codes) }
    }
}

/// What the camera sees, turned as the screen is.
final class LabelPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    private var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private let camera: LabelCamera
    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var rotation: NSKeyValueObservation?

    init(camera: LabelCamera) {
        self.camera = camera
        super.init(frame: .zero)
        preview.session = camera.session
        preview.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { nil }

    /// The frame that a code is read in.
    static func area(in size: CGSize) -> CGRect {
        let width = min(size.width * 0.8, size.height * 0.6, 360), height = width * 0.75
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if coordinator == nil, let device = LabelCamera.camera() {
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
            self.coordinator = coordinator
            rotation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.setNeedsLayout() }
            }
        }
        // There is only a connection once the camera is configured.
        guard let connection = preview.connection else { return }
        if let angle = coordinator?.videoRotationAngleForHorizonLevelPreview, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        camera.look(at: preview.metadataOutputRectConverted(fromLayerRect: Self.area(in: bounds.size)))
    }
}
