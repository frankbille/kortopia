import CardScanner
import SwiftUI

struct ScanView: View {
    let scanner: Scanner
    @State private var showRecent = DebugLaunch.screen == "recent"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var panelHeight = 220.0
    @Environment(\.returns) private var returns
    @Environment(\.priceText) private var priceText

    var body: some View {
        Group {
            switch scanner.camera {
            case .denied: denied
            case .unavailable:
                ContentUnavailableView("No camera", systemImage: "camera", description: Text("Kortopia needs a camera to scan cards."))
            default: scanning
            }
        }
        .background(CoverWatcher { if scanner.cover != $0 { scanner.cover = $0 } })
        .sheet(isPresented: $showRecent) { RecentView(model: scanner.model) }
        .onChange(of: returns) {
            showRecent = false
            scanner.model.closePreview()
        }
        .sheet(item: previewed) { ScanPreview(model: scanner.model, card: $0) }
        .saveFailedAlert(scanner.model.portfolio, active: !showRecent && scanner.model.previewed == nil)
        .sensoryFeedback(.success, trigger: scanner.model.foundCount)
        .onChange(of: scanner.model.foundCount) { announce() }
        .sensoryFeedback(.success, trigger: scanner.model.chosenCount)
        .onChange(of: scanner.model.chosenCount) { announceAdded() }
    }

    private var previewed: Binding<Card?> {
        Binding(get: { scanner.model.previewed }, set: { if $0 == nil { scanner.model.closePreview() } })
    }

    private var denied: some View {
        ContentUnavailableView {
            Label("The camera is off for Kortopia", systemImage: "camera")
        } description: {
            Text("Allow the camera in Settings to scan cards.")
        } actions: {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var scanning: some View {
        GeometryReader { safe in
            let insets = safe.safeAreaInsets
            GeometryReader { full in
                let layout = ScanLayout(size: full.size, insets: insets, panelHeight: min(panelHeight, 264))
                let frame = full.size.width > full.size.height ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920)
                let guide = CardGeometry.viewRect(for: layout.area.guide(in: frame), frame: frame, view: full.size)
                ZStack {
                    Color.black
                    picture(guide: guide)
                    GuideOverlay(rect: guide, found: isFound)
                    controls
                        // Larger icons don't fit in the round buttons.
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, insets.top + 4)
                        .padding(.trailing, insets.trailing + 16)
                    ResultPanel(model: scanner.model)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .frame(width: layout.panel.width, height: layout.panel.height)
                        .glassEffect(.regular, in: .rect(cornerRadius: 28))
                        .position(x: layout.panel.midX, y: layout.panel.midY)
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isFound)
                .onChange(of: layout.area, initial: true) { scanner.pipeline.area = layout.area }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private func picture(guide: CGRect) -> some View {
        if let frame = scanner.frame {
            Color.clear.overlay { Image(uiImage: frame).resizable().scaledToFill() }.clipped().accessibilityHidden(true)
        } else if let device = scanner.device {
            CameraPreview(camera: device).accessibilityHidden(true)
        } else if case .found(let result) = scanner.model.state {
            // Without a camera, the sample card stands where a card would be held.
            CardImageView(result.card)
                .frame(width: guide.width * 0.92, height: guide.height * 0.92)
                .position(x: guide.midX, y: guide.midY)
        }
    }

    private var controls: some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                Button { scanner.toggleTorch() } label: {
                    Image(systemName: scanner.torch ? "flashlight.on.fill" : "flashlight.off.fill").frame(width: 30, height: 34)
                }
                .accessibilityLabel(Text("Torch"))
                .accessibilityValue(scanner.torch ? Text("On") : Text("Off"))
                Button { showRecent = true } label: {
                    Image(systemName: "clock.arrow.circlepath").frame(width: 30, height: 34)
                }
                .accessibilityLabel(Text("Scanned cards"))
            }
            .font(.title3)
            .foregroundStyle(.white)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
        }
    }

    private var isFound: Bool {
        if case .found = scanner.model.state { true } else { false }
    }

    private func announce() {
        guard case .found(let result) = scanner.model.state else { return }
        let price = priceText.text(result.prices, version: result.version)
        AccessibilityNotification.Announcement("\(result.card.name), \(result.card.setName), \(result.card.displayNumber), \(price)").post()
    }

    private func announceAdded() {
        guard case .found(let result) = scanner.model.state else { return }
        AccessibilityNotification.Announcement("\(String(localized: "Added (\(result.addedCount))")), \(result.card.name)").post()
    }
}

/// Where the panel goes and what is left for the card: below on a tall screen, beside on a wide one.
/// Fixed by the screen, so that the guide never moves while scanning.
struct ScanLayout {
    let panel: CGRect
    let area: GuideArea

    init(size: CGSize, insets: EdgeInsets, panelHeight: CGFloat) {
        let top = insets.top + 58
        if size.width > size.height {
            let width = min(440, size.width * 0.4)
            panel = CGRect(x: size.width - insets.trailing - 16 - width, y: (size.height - panelHeight) / 2,
                           width: width, height: panelHeight)
            area = GuideArea(view: size, clear: CGRect(x: insets.leading, y: top, width: panel.minX - 12 - insets.leading,
                                                       height: size.height - top - max(insets.bottom, 16)))
        } else {
            let width = min(size.width - 24, 560)
            panel = CGRect(x: (size.width - width) / 2, y: size.height - max(insets.bottom, 12) - 8 - panelHeight,
                           width: width, height: panelHeight)
            area = GuideArea(view: size, clear: CGRect(x: 0, y: top, width: size.width, height: panel.minY - 6 - top))
        }
    }
}
