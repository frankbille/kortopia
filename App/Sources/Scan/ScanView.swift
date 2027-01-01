import CardScanner
import SwiftUI

struct ScanView: View {
    let scanner: Scanner
    @State private var showRecent = DebugLaunch.screen == "recent"
    @State private var askCancel = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var panelHeight = 220.0
    /// For what is above and below the camera in trade mode on an iPad.
    @ScaledMetric(relativeTo: .body) private var textScale = 1.0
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
        .overlay { SearchPresenter(model: scanner.model, searching: searching) }
        .onChange(of: returns) {
            showRecent = false
            askCancel = false
            scanner.model.searching = false
            scanner.model.closePreview()
            scanner.model.closeCloserLook()
            scanner.model.skipRejected()
        }
        .sheet(item: front) {
            switch $0 {
            case .preview(let card): ScanPreview(model: scanner.model, card: card)
            case .picture(let card): KnownPictureView(card: card)
            case .search(let rejected): RightCardView(model: scanner.model, rejected: rejected)
            }
        }
        .saveFailedAlert(scanner.model.portfolio, active: !showRecent && front.wrappedValue == nil && !trade.reviewing)
        .sensoryFeedback(.success, trigger: scanner.model.foundCount)
        .onChange(of: scanner.model.foundCount) { announce() }
        .onChange(of: knownPicture) { if let knownPicture { AccessibilityNotification.Announcement(knownPicture).post() } }
        // In trade mode that is a card like any scanned one.
        .sensoryFeedback(trigger: scanner.model.chosenCount) { _, _ in trade.isOn ? nil : .success }
        .onChange(of: scanner.model.chosenCount) { announceAdded() }
        .sheet(item: opened) { TradeCardView(trade: trade, portfolio: scanner.model.portfolio, id: $0.id) }
        .sheet(isPresented: reviewing) { TradeReview(trade: trade, portfolio: scanner.model.portfolio) }
        .onChange(of: returns) {
            trade.opened = nil
            trade.closeReview()
        }
        .onChange(of: trade.list != nil, initial: true) { scanner.reading = trade.list != nil }
        .modifier(TradeFeedback(trade: trade))
        .alert("Cancel the trade?", isPresented: $askCancel) {
            Button("Cancel the trade", role: .destructive) { scanner.model.cancelTrade() }
            Button("Keep trading", role: .cancel) {}
        } message: {
            Text("The cards are removed from both sides. Your portfolio isn't changed.")
        }
        // Somebody who listens or uses switches needs longer to get to Undo than it stays.
        .onAppear { trade.undoStays = { UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning } }
    }

    private var trade: Trade { scanner.model.trade }

    /// The search by hand, open while the model says so: a sheet like the others, and closed with them.
    private var searching: Binding<Bool> {
        Binding(get: { scanner.model.searching }, set: { scanner.model.searching = $0 })
    }

    private struct Opened: Identifiable { let id: UUID }

    private var opened: Binding<Opened?> {
        Binding(get: { trade.opened.map(Opened.init) }, set: { if $0 == nil { trade.opened = nil } })
    }

    private var reviewing: Binding<Bool> {
        Binding(get: { trade.reviewing }, set: { if !$0 { trade.closeReview() } })
    }

    /// The sheet about the scanned card. One for both, as "Wrong card" in the larger view leads from the first to the second.
    private enum Front: Identifiable {
        case preview(Card), picture(Card), search(Rejection)

        var id: String {
            switch self {
            case .preview(let card): card.id
            case .picture(let card): "picture \(card.id)"
            case .search(let rejected): rejected.id.uuidString
            }
        }
    }

    private var front: Binding<Front?> {
        let model = scanner.model
        return Binding(get: { model.rejected.map(Front.search) ?? model.previewed.map(Front.preview) ?? model.closerLook.map(Front.picture) }, set: {
            guard $0 == nil else { return }
            model.closePreview()
            model.closeCloserLook()
            model.skipRejected()
        })
    }

    /// What the panel says when only the picture is known.
    private var knownPicture: String? {
        guard case .knownPicture(let script, _) = scanner.model.state else { return nil }
        return String(localized: ResultPanel.knownPicture(script))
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
                let edges = Insets(top: insets.top, leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing)
                let scale = min(textScale, 1.3), height = min(panelHeight, 264)
                let layout = trade.isOn ? TradeLayout(size: full.size, insets: edges, panelHeight: height,
                                                      balanceHeight: 88 * scale, latestHeight: 100 * scale) : nil
                let normal = ScanLayout(size: full.size, insets: edges, panelHeight: height)
                let whole = CGRect(origin: .zero, size: full.size)
                let camera = layout?.camera ?? whole
                let area = layout?.area ?? normal.area
                let frame = full.size.width > full.size.height ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920)
                let guide = CardGeometry.viewRect(for: area.guide(in: frame), frame: frame, view: camera.size)
                let board = layout.flatMap { $0.kind == .phone ? nil : $0 }
                ZStack {
                    Color.black
                    // The same views in both modes and however the iPad is turned, so that the camera picture is never made anew.
                    ZStack {
                        picture(guide: guide)
                        GuideOverlay(rect: guide, found: outline, outlined: !(layout?.kind == .phone && trade.list != nil))
                        if trade.isOn, scanner.model.state == .looking { looking(guide) }
                    }
                    .frame(width: camera.width, height: camera.height)
                    .clipShape(.rect(cornerRadius: board == nil ? 0 : 24))
                    .position(x: camera.midX, y: camera.midY)
                    // In trade mode the top row has no room for the search: it stands beside the card frame
                    // instead, at its lower end. The frame depends only on the screen, so the place is the
                    // same with and without a card on the panel. Outside the camera view, which is clipped on an iPad.
                    if trade.isOn, let layout {
                        tradeSearchButton(guide: guide, layout: layout)
                    }
                    buttons(searchInRow: !trade.isOn)
                        // Larger icons don't fit in the round buttons.
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, board == nil ? insets.top + 4 : 10)
                        .padding(.leading, board == nil ? insets.leading + 16 : 10)
                        .padding(.trailing, board == nil ? insets.trailing + 16 : 10)
                        .placed(board?.camera ?? whole)
                    if let board {
                        TradeBoard(model: scanner.model, layout: board)
                    } else if let layout {
                        TradePanel(model: scanner.model, layout: layout)
                    } else {
                        ResultPanel(model: scanner.model)
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .frame(width: normal.panel.width, height: normal.panel.height)
                            .glassEffect(.regular, in: .rect(cornerRadius: 28))
                            .position(x: normal.panel.midX, y: normal.panel.midY)
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: outlined)
                .onChange(of: area, initial: true) { scanner.pipeline.area = area }
                // There are no lists to open beside the camera.
                .onChange(of: layout?.kind) { if layout?.kind != .phone { trade.list = nil } }
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private func picture(guide: CGRect) -> some View {
        if let frame = scanner.frame {
            Color.clear.overlay { Image(uiImage: frame).resizable().scaledToFill() }.clipped().accessibilityHidden(true)
        } else if let device = scanner.device {
            CameraPreview(camera: device).accessibilityHidden(true)
        } else if let card = sample {
            // Without a camera, the sample card stands where a card would be held.
            card
                .frame(width: guide.width * 0.92, height: guide.height * 0.92)
                .position(x: guide.midX, y: guide.midY)
        } else {
            Color.clear
        }
    }

    private var sample: CardImageView? {
        if trade.isOn { return trade.latest.map { CardImageView($0.card) } }
        if case .found(let result) = scanner.model.state { return CardImageView(result.card) }
        return nil
    }

    /// The search by hand in trade mode: beside the card frame, at its lower end with the bottom edge level
    /// with the frame's. On a phone a 36 point circle with a 44 by 44 area that reacts to a tap, centered in
    /// the strip beside the frame, so that it touches no frame on any phone. On an iPad held upright the size
    /// of the other buttons there. On an iPad in landscape centered between the frame and the edge of the list
    /// on the trailing side, as large as touches nothing, and with a tap area that never covers the list.
    private func tradeSearchButton(guide: CGRect, layout: TradeLayout) -> some View {
        let camera = layout.camera
        // The guide is relative to the camera view.
        let frameMaxX = camera.origin.x + guide.maxX, frameMaxY = camera.origin.y + guide.maxY
        let visual: CGFloat, circleX: CGFloat, tapX: CGFloat
        switch layout.kind {
        case .phone:
            visual = 36
            circleX = searchFloatX(guide: guide, in: camera.size, visual: visual)
            tapX = circleX
        case .stacked:
            visual = 44
            circleX = camera.origin.x + searchFloatX(guide: guide, in: camera.size, visual: visual)
            tapX = circleX
        case .columns:
            let edge = layout.theirs.minX, space = edge - frameMaxX
            visual = min(36, max(24, space - 8))
            circleX = frameMaxX + space / 2
            // The area that reacts to a tap stays clear of the list, even where the space is narrow.
            tapX = min(circleX, edge - 24)
        }
        // The icon follows the circle's size, keeping the air around it that the 36 point circle has.
        let iconScale = visual / 36
        return Button { scanner.model.searching = true } label: {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .scaleEffect(iconScale)
                .foregroundStyle(.white)
                .frame(width: visual, height: visual)
                .glassEffect(.regular.interactive(), in: .circle)
                .offset(x: circleX - tapX)
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .contentShape(.rect)
        // Larger icons don't fit in the round buttons, as on the top row.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityLabel(Text("Search for a card"))
        .position(x: tapX, y: frameMaxY - visual / 2)
    }

    /// Centered in the strip beside the frame, trailing side first; on the biggest phones, where neither
    /// strip is as wide as the circle plus its margins, centered in the wider strip and kept on the screen.
    private func searchFloatX(guide: CGRect, in view: CGSize, visual: CGFloat) -> CGFloat {
        let trailing = view.width - guide.maxX, leading = guide.minX
        if trailing >= visual + 16 { return guide.maxX + trailing / 2 }
        if leading >= visual + 16 { return leading / 2 }
        let center = trailing >= leading - 1 ? guide.maxX + trailing / 2 : leading / 2
        return min(max(center, visual / 2 + 2), view.width - visual / 2 - 2)
    }

    /// That the next card is being looked at, as the panel says when not trading.
    private func looking(_ guide: CGRect) -> some View {
        Label("Looking…", systemImage: "sparkle.magnifyingglass")
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .position(x: guide.midX, y: guide.maxY - 28)
    }

    private func buttons(searchInRow: Bool) -> some View {
        HStack(alignment: .top) {
            // The done button gets what is left.
            tradeButton.layoutPriority(1)
            Spacer(minLength: 8)
            controls(searchInRow: searchInRow)
        }
        // Clear of the buttons of a window on an iPad, within what is left of the width.
        .containerCornerOffset(.leading, sizeToFit: true)
    }

    /// Without the word in a narrow window on an iPad, where the window's own buttons take some of the width.
    private var tradeButton: some View {
        ViewThatFits(in: .horizontal) {
            tradeButton(word: true)
            tradeButton(word: false)
        }
    }

    private func tradeButton(word: Bool) -> some View {
        let on = trade.isOn
        return Button { scanner.model.setTrading(!on) } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right")
                if word { Text("Trade").lineLimit(1) }
                if on {
                    Image(systemName: "xmark").font(.footnote.bold())
                } else if !trade.cards.isEmpty {
                    Text(verbatim: "\(trade.cards.count)").monospacedDigit()
                }
            }
            .font(.headline)
            .foregroundStyle(on ? .black : .white)
            .frame(height: 34)
        }
        .buttonStyle(.glass(on ? .regular.tint(.accentColor).interactive() : .regular.interactive()))
        .buttonBorderShape(.capsule)
        .accessibilityLabel(Text("Trade"))
        .accessibilityValue(tradeState)
        .accessibilityAddTraits(.isToggle)
    }

    /// For VoiceOver: also the number, when it is shown.
    private var tradeState: String {
        if trade.isOn { return String(localized: "On") }
        let off = String(localized: "Off")
        return trade.cards.isEmpty ? off : off + ", " + String(localized: "\(trade.cards.count) cards")
    }

    /// The search by hand. In the top row, except in trade mode, where it stands beside the card frame.
    private var searchButton: some View {
        Button { scanner.model.searching = true } label: {
            Image(systemName: "magnifyingglass").frame(width: 30, height: 34)
        }
        .accessibilityLabel(Text("Search for a card"))
    }

    private func controls(searchInRow: Bool) -> some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                // First, so that nothing that is there moves: the row grows into the space beside it.
                if searchInRow { searchButton }
                if trade.isOn { doneButton.kept(!trade.cards.isEmpty, reduceMotion: reduceMotion) }
                Button { scanner.toggleTorch() } label: {
                    Image(systemName: scanner.torch ? "flashlight.on.fill" : "flashlight.off.fill").frame(width: 30, height: 34)
                }
                .accessibilityLabel(Text("Torch"))
                .accessibilityValue(scanner.torch ? Text("On") : Text("Off"))
                if trade.isOn {
                    cancelButton.kept(!trade.cards.isEmpty, reduceMotion: reduceMotion)
                } else {
                    Button { showRecent = true } label: {
                        Image(systemName: "clock.arrow.circlepath").frame(width: 30, height: 34)
                    }
                    .accessibilityLabel(Text("Scanned cards"))
                }
            }
            .font(.title3)
            .foregroundStyle(.white)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
        }
    }

    /// Finishes the trade: opens what changes in the portfolio. Only the checkmark where the word doesn't fit.
    private var doneButton: some View {
        let choosing = if case .choose = scanner.model.state { true } else { false }
        return ViewThatFits(in: .horizontal) {
            Button { _ = trade.review() } label: {
                HStack(spacing: 6) {
                    // Else VoiceOver takes it for a selected button.
                    Image(systemName: "checkmark").accessibilityHidden(true)
                    Text("Done").lineLimit(1)
                }
                .font(.headline)
                .fixedSize()
                .frame(height: 34)
            }
            .buttonBorderShape(.capsule)
            .accessibilityLabel(Text("Done"))
            .accessibilityRemoveTraits(.isSelected)
            .accessibilityHint(Text("Shows what changes in your portfolio"))
            .disabled(choosing)
            Button { _ = trade.review() } label: {
                Image(systemName: "checkmark").accessibilityHidden(true).frame(width: 30, height: 34)
            }
            .accessibilityLabel(Text("Done"))
            .accessibilityRemoveTraits(.isSelected)
            .accessibilityHint(Text("Shows what changes in your portfolio"))
            .disabled(choosing)
        }
    }

    private var cancelButton: some View {
        Button { askCancel = true } label: {
            Image(systemName: "trash").frame(width: 30, height: 34)
        }
        .accessibilityLabel(Text("Cancel the trade"))
    }

    /// The colour of the outline: the latest card's side while it is the last thing that happened.
    private var outline: AnyShapeStyle? {
        if isFound { return AnyShapeStyle(.tint) }
        guard trade.isOn, scanner.model.state == .idle, trade.lastRemoval == nil, let latest = trade.latest else { return nil }
        return AnyShapeStyle(latest.side.color)
    }

    /// For the animation.
    private var outlined: Bool { outline != nil }

    private var isFound: Bool {
        if case .found = scanner.model.state { true } else { false }
    }

    private func announce() {
        guard case .found(let result) = scanner.model.state else { return }
        let price = priceText.text(result.prices, version: result.version)
        AccessibilityNotification.Announcement(CardLabel.list(result.card.spokenName, [result.card.setLabel, result.card.displayNumber, price])).post()
    }

    private func announceAdded() {
        guard case .found(let result) = scanner.model.state else { return }
        AccessibilityNotification.Announcement(CardLabel.list([AttributedString(localized: "Added (\(result.addedCount))"), result.card.spokenName])).post()
    }
}

private extension View {
    /// Out of sight without what it works on, but in its place, so that no other button moves. A clear one would still have its glass.
    func kept(_ visible: Bool, reduceMotion: Bool) -> some View {
        ZStack {
            hidden()
            if visible { transition(.opacity) }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: visible)
    }
}

/// Presents the search by hand: a sheet on a phone, the whole screen where there is room for the lists beside each other.
/// A presenter of its own, so that how it presents is only for this sheet and not for the others on the scan screen.
/// The search and its text live here and not in the presented view: crossing 700 points swaps the sheet for a full
/// screen cover, and a new view would start with an empty field and nothing chosen.
private struct SearchPresenter: View {
    let model: ScanModel
    let searching: Binding<Bool>
    @State private var wide = false
    @State private var search: CardSearch
    @State private var text = ""

    init(model: ScanModel, searching: Binding<Bool>) {
        self.model = model
        self.searching = searching
        _search = State(initialValue: CardSearch(catalog: model.portfolio.catalog, language: "en"))
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { wide = $0 >= 700 }
            .sheet(isPresented: Binding(get: { searching.wrappedValue && !wide }, set: { searching.wrappedValue = $0 })) {
                SearchView(model: model, search: search, text: $text)
            }
            .fullScreenCover(isPresented: Binding(get: { searching.wrappedValue && wide }, set: { searching.wrappedValue = $0 })) {
                SearchView(model: model, search: search, text: $text)
            }
            // A closed search starts blank the next time it is opened.
            .onChange(of: searching.wrappedValue) { _, open in
                if !open {
                    text = ""
                    search = CardSearch(catalog: model.portfolio.catalog, language: "en")
                }
            }
    }
}
