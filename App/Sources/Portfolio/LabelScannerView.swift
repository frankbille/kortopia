import SwiftUI

/// Reads the number from the code on the label of a graded card. What a code says is never shown.
struct LabelScannerView: View {
    /// The one that is chosen.
    let company: String?
    let list: GradingList
    let found: (LabelCode.Found) -> Void

    @State private var camera: LabelCamera?
    @State private var state = LabelCamera.State.starting
    @State private var reader = LabelReader()
    @State private var message: String?
    @State private var torch = false
    @State private var done = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Scanner.self) private var scanner

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch state {
            case .starting, .running:
                if let camera { picture(camera) }
            case .denied:
                ContentUnavailableView {
                    Label("The camera is off for Kortopia", systemImage: "camera")
                } description: {
                    Text("You can still type the number.")
                } actions: {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .unavailable:
                ContentUnavailableView("There is no camera here. You can still type the number.", systemImage: "camera")
            }
        }
        .overlay(alignment: .top) { buttons }
        .overlay(alignment: .bottom) {
            if let message {
                Text(verbatim: message).font(.callout).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: .rect(cornerRadius: 14))
                    .frame(maxWidth: 480)
                    .padding()
            }
        }
        // A camera screen is dark, whatever the rest of the app is.
        .environment(\.colorScheme, .dark)
        .onAppear(perform: open)
        .onDisappear { camera?.stop() }
        .onChange(of: scenePhase) {
            if scenePhase == .background {
                torch = false
                camera?.stop()
            } else if scenePhase == .active {
                camera?.start()
            }
        }
    }

    private func picture(_ camera: LabelCamera) -> some View {
        GeometryReader { geometry in
            let area = LabelPreviewView.area(in: geometry.size)
            ZStack {
                LabelPreview(camera: camera, running: state == .running)
                RoundedRectangle(cornerRadius: 16).strokeBorder(.white, lineWidth: 3)
                    .frame(width: area.width, height: area.height)
                    .position(x: area.midX, y: area.midY)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var buttons: some View {
        HStack {
            Button { dismiss() } label: { symbol("xmark") }
                .accessibilityLabel(Text("Close"))
            Spacer()
            if state == .running, LabelCamera.camera()?.hasTorch == true {
                Button {
                    torch.toggle()
                    camera?.setTorch(torch)
                } label: {
                    symbol(torch ? "flashlight.on.fill" : "flashlight.off.fill")
                }
                .accessibilityLabel(Text("Torch"))
                .accessibilityValue(torch ? Text("On") : Text("Off"))
            }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .padding()
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 17, weight: .semibold)).frame(width: 30, height: 34)
    }

    private func open() {
        if DebugLaunch.camera == "denied" {
            state = .denied
            return
        }
        // It may still run for a moment after the Scan tab was left.
        scanner.letGoOfCamera()
        let camera = LabelCamera(onState: { new in Task { @MainActor in state = new } }, onCodes: { codes in
            Task { @MainActor in
                see(codes.map { LabelReader.Seen(text: $0.text, isShopCode: $0.isShopCode, isTwoDimensional: $0.isTwoDimensional) })
            }
        })
        self.camera = camera
        camera.start()
        launched()
    }

    private func see(_ codes: [LabelReader.Seen]) {
        guard !done else { return }
        switch reader.see(codes, chosen: company, list: list) {
        case .found(let number):
            done = true
            camera?.stop()
            found(number)
        case .notUnderstood:
            let text = if let company = company.flatMap({ list[$0] }) {
                String(localized: "This code doesn't have a number from \(company.name). You can type it instead.")
            } else {
                String(localized: "This code isn't from a grading company. You can type the number instead.")
            }
            message = text
            AccessibilityNotification.Announcement(text).post()
        case nil: break
        }
    }

    /// The codes of the launch arguments, as if the camera had seen them.
    private func launched() {
        guard DebugLaunch.screen == "grading-code" else { return }
        let code = DebugLaunch.code.map { LabelReader.Seen(text: $0, isShopCode: false, isTwoDimensional: true) }
        let shop = DebugLaunch.shopCode.map { LabelReader.Seen(text: $0, isShopCode: true, isTwoDimensional: false) }
        guard let seen = code ?? shop else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            for _ in 0..<LabelReader.sightings { see([seen]) }
        }
    }
}

private struct LabelPreview: UIViewRepresentable {
    let camera: LabelCamera
    /// Running, it has a picture to lay out.
    let running: Bool

    func makeUIView(context: Context) -> LabelPreviewView { LabelPreviewView(camera: camera) }
    func updateUIView(_ view: LabelPreviewView, context: Context) { view.setNeedsLayout() }
}
