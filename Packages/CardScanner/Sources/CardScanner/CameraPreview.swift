#if os(iOS)
import AVFoundation
import SwiftUI

/// The live camera picture, filling its frame. `CardGeometry.visibleRect` and `viewRect` map between the two.
public struct CameraPreview: UIViewRepresentable {
    private let camera: Camera

    public init(camera: Camera) { self.camera = camera }

    public final class PreviewView: UIView {
        public override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    public func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView(), layer = view.layer as! AVCaptureVideoPreviewLayer
        layer.session = camera.session
        layer.videoGravity = .resizeAspectFill
        camera.attach(layer)
        return view
    }

    public func updateUIView(_ view: PreviewView, context: Context) {}
}
#endif
