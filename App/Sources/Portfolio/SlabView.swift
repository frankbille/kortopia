import CardScanner
import CoreImage
import KortopiaKit
import SwiftUI

/// A graded card in its case: the plastic case, the company's label and the card's picture inside, drawn from a
/// SlabLabel and the SlabDesign of the company. One drawing path for every company: the design says what sits
/// where, this view draws it. The whole slab is one VoiceOver element; the picture inside stays hidden, as
/// CardImageView already is.
struct SlabView: View {
    /// The case's width over its height, from the real cases.
    static let aspect = 79.4 / 133.4

    let label: SlabLabel
    let card: SavedCard
    /// Resolved by the caller: the company's design, with BGS's panel colored by the grade, else the neutral one.
    let design: SlabDesign
    /// For the small chips: no code image, no cert line, and no name in the stand-in where there is no picture.
    var compact = false

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var codes: [String: UIImage] = [:]

    var body: some View {
        Color.clear
            .aspectRatio(Self.aspect, contentMode: .fit)
            .overlay { GeometryReader { geometry in caseView(in: geometry.size) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(voiceOver)
    }

    /// "(company) (grade)", with the grade's title when it has one. The label is never read piece by piece.
    private var voiceOver: Text {
        var string = "\(label.company) \(label.grade)"
        if let title = label.gradeTitle { string += ", \(title)" }
        return Text(verbatim: string)
    }

    /// Where a piece of the label is drawn: in which colors, and how large the code image and the logo may be.
    /// The text takes the width its column or strip gives it.
    private struct Zone {
        var labelWidth: CGFloat
        var alignment: HorizontalAlignment
        var text: Color
        var dim: Color
        /// The largest the logo may be.
        var boxWidth: CGFloat
        var boxHeight: CGFloat
        /// The largest the code image may be.
        var codeWidth: CGFloat = 0
        var codeHeight: CGFloat = 0
        /// The text in capitals, whatever the design says.
        var caps = false
        /// A text size of its own, instead of the item's (the company's name in CGC's header).
        var factor: CGFloat? = nil
    }

    /// The space a frame or an outline takes at the label's edge, plus a margin inside it, so that no text touches
    /// the line. 0 when the label has neither, so that its strips span the full width (CGC's header, ACE's footer).
    private func contentInset(width: CGFloat, frameWidth: CGFloat, outlineInset: CGFloat) -> CGFloat {
        let edged = design.frame != nil || design.outline != nil
        return max(frameWidth, outlineInset) + (edged ? width * 0.025 : 0)
    }
}

// MARK: The case

extension SlabView {
    private func caseView(in size: CGSize) -> some View {
        let (w, h) = (size.width, size.height)
        let design = design
        let corner = w * 0.05
        let top = h * 0.045, labelH = h * 0.25, gap = h * 0.035
        let labelInset = w * 0.04, labelW = w - 2 * labelInset
        let cardW = w * 0.75, cardH = cardW / CardGeometry.aspect
        let cardY = top + labelH + gap + (h - top - labelH - gap - h * 0.035 - cardH) / 2
        let cardX = (w - cardW) / 2
        let seam = w * 0.015
        let frameW = design.frame.map { labelW * $0.width } ?? 0
        let outlineInset = design.outline.map { labelW * $0.inset } ?? 0
        let inset = contentInset(width: labelW, frameWidth: frameW, outlineInset: outlineInset)
        return ZStack(alignment: .topLeading) {
            // The plastic: a faint tint and an edge that reads in both appearances, so the case is seen as an object.
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(LinearGradient(colors: [Color.primary.opacity(0.07), Color.primary.opacity(0.03), Color.primary.opacity(0.05)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: max(0.75, w * 0.006))
            // A mat around the card (BGS).
            if let mat = design.mat {
                RoundedRectangle(cornerRadius: cardW * 0.048 + w * 0.012, style: .continuous)
                    .fill(mat)
                    .frame(width: cardW + w * 0.05, height: cardH + w * 0.05)
                    .offset(x: cardX - w * 0.025, y: cardY - w * 0.025)
            }
            // The card's picture, in the case. On a light mat it is drawn in the light appearance, so that the
            // stand-in's text stays dark on light in both appearances; a loaded picture is unaffected.
            CardImageView(card, size: compact ? .small : .large, standinText: !compact)
                .environment(\.colorScheme, design.mat == nil ? colorScheme : .light)
                .frame(width: cardW, height: cardH)
                .offset(x: cardX, y: cardY)
            // The ledge around the card.
            RoundedRectangle(cornerRadius: cardW * 0.048 + w * 0.01, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: max(0.5, w * 0.004))
                .frame(width: cardW + w * 0.03, height: cardH + w * 0.03)
                .offset(x: cardX - w * 0.015, y: cardY - w * 0.015)
            // The label.
            labelView(width: labelW, height: labelH, frameWidth: frameW, outlineInset: outlineInset)
                .offset(x: labelInset, y: top)
            // Light on the plastic, over everything.
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.07), Color.clear, Color.white.opacity(0.04)],
                                     startPoint: .top, endPoint: .bottom))
            // The seam, just inside the edge.
            RoundedRectangle(cornerRadius: corner - seam, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: max(0.5, w * 0.005))
                .frame(width: w - 2 * seam, height: h - 2 * seam)
                .offset(x: seam, y: seam)
            // The logo at the label's top edge (TAG), in the space the design keeps free above the columns, so that
            // the name written as text is whole in both appearances and not cut by the edge.
            if let color = design.looseLogo {
                logoView(in: Zone(labelWidth: labelW, alignment: .center, text: color, dim: color,
                                  boxWidth: labelW * 0.4, boxHeight: labelH * 0.1))
                    .frame(width: labelW, alignment: .center)
                    .offset(x: labelInset, y: top + inset + labelH * 0.012)
            }
        }
    }
}

// MARK: The label

extension SlabView {
    private func labelView(width: CGFloat, height: CGFloat, frameWidth: CGFloat, outlineInset: CGFloat) -> some View {
        let design = design
        let inset = contentInset(width: width, frameWidth: frameWidth, outlineInset: outlineInset)
        let contentWidth = width - 2 * inset
        let contentH = height - 2 * inset
        let headerH = design.header.map { contentH * $0.height } ?? 0
        let footerH = design.footer.map { contentH * $0.height } ?? 0
        let topInsetH = contentH * design.topInset
        let mainH = contentH - headerH - footerH - topInsetH
        return VStack(spacing: 0) {
            if let header = design.header {
                headerView(header, width: width, inset: inset, height: headerH)
            }
            mainView(width: contentWidth, height: mainH)
                .padding(.top, topInsetH)
            if let footer = design.footer {
                footerView(footer, width: width, inset: inset, height: footerH)
            }
        }
        .padding(.vertical, inset)
        .frame(width: width, height: height)
        .background(labelBackground)
        .clipShape(RoundedRectangle(cornerRadius: width * 0.025, style: .continuous))
        .overlay(frameOverlay(width: width, frameWidth: frameWidth))
        .overlay(outlineOverlay(width: width))
    }

    @ViewBuilder
    private var labelBackground: some View {
        if design.background.count > 1 {
            LinearGradient(colors: design.background, startPoint: .top, endPoint: .bottom)
        } else {
            design.background[0]
        }
    }

    @ViewBuilder
    private func frameOverlay(width: CGFloat, frameWidth: CGFloat) -> some View {
        if let frame = design.frame, frameWidth > 0 {
            RoundedRectangle(cornerRadius: width * 0.025, style: .continuous)
                .strokeBorder(frame.color, lineWidth: frameWidth)
        }
    }

    @ViewBuilder
    private func outlineOverlay(width: CGFloat) -> some View {
        if let outline = design.outline {
            let inset = width * outline.inset
            RoundedRectangle(cornerRadius: max(0, width * 0.025 - inset), style: .continuous)
                .strokeBorder(outline.color, lineWidth: max(0.75, width * 0.006))
                .padding(inset)
        }
    }

    private func mainView(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if design.frosted { frostedArt() }
            columnsView(width: width, height: height)
        }
        .frame(width: width, height: height)
        .clipped()
    }

    /// The card's own picture, scaled to cover, blurred and frosted (ACE's art zone). No stand-in text: the frost
    /// is the card's picture, and a placeholder's name would only show as a ghost in it.
    private func frostedArt() -> some View {
        GeometryReader { geometry in
            let aspect = CardGeometry.aspect
            let coverW = max(geometry.size.width, geometry.size.height * aspect) * 1.2
            ZStack {
                CardImageView(card, size: compact ? .small : .large, standinText: false)
                    .frame(width: coverW, height: coverW / aspect)
                    .blur(radius: max(1, geometry.size.width * 0.03))
                Color.white.opacity(0.45)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
    }

    private func columnsView(width: CGFloat, height: CGFloat) -> some View {
        let design = design
        let fixed = design.columns.compactMap(\.width).reduce(0, +)
        let flexible = design.columns.filter { $0.width == nil }.count
        let rest = flexible > 0 ? width * (1 - fixed) / CGFloat(flexible) : 0
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(design.columns.enumerated()), id: \.offset) { index, column in
                if index > 0, let divider = design.divider {
                    Rectangle()
                        .fill(divider)
                        .frame(width: max(0.5, width * 0.005), height: height * 0.8)
                        .padding(.top, height * 0.1)
                }
                columnView(column, width: column.width.map { width * $0 } ?? rest, height: height, labelWidth: width)
            }
        }
        .frame(width: width, height: height)
    }

    private func columnView(_ column: SlabDesign.Column, width: CGFloat, height: CGFloat, labelWidth: CGFloat) -> some View {
        let design = design
        let inset = labelWidth * 0.03
        let inner = width - 2 * inset
        let zone = Zone(labelWidth: labelWidth, alignment: column.alignment,
                        text: column.text ?? design.text, dim: column.text ?? design.dim,
                        boxWidth: inner * 0.8, boxHeight: height * 0.2,
                        codeWidth: inner * design.codeBox.width, codeHeight: height * design.codeBox.height)
        return VStack(alignment: column.alignment, spacing: height * 0.015) {
            ForEach(column.items, id: \.self) { item in
                itemView(item, in: zone)
            }
        }
        .padding(.horizontal, inset)
        .padding(.vertical, height * 0.04)
        .frame(minWidth: width, maxWidth: width, maxHeight: .infinity,
               alignment: Alignment(horizontal: column.alignment, vertical: .center))
        .background(column.background)
    }

    /// The strip at the top of the label: the design's items in their order. The logo sits at the leading edge and
    /// the rest is centered in what is left of the strip. When there is no logo image the logo item writes the
    /// company's name as text, and a company item is left out so that the name is not drawn twice.
    private func headerView(_ strip: SlabDesign.Strip, width: CGFloat, inset: CGFloat, height: CGFloat) -> some View {
        let design = design
        let contentWidth = width - 2 * inset
        let padding = inset + contentWidth * 0.03
        let inner = width - 2 * padding
        let text = strip.text ?? design.text
        let hasLogo = label.design.flatMap { GradingLogos.image(forCode: $0) } != nil
        let items = strip.items.filter { $0 != .company || hasLogo || !strip.items.contains(.logo) }
        return HStack(spacing: inner * 0.025) {
            ForEach(items, id: \.self) { item in
                if item == .logo {
                    itemView(item, in: Zone(labelWidth: contentWidth, alignment: .leading, text: text, dim: text,
                                            boxWidth: inner * 0.16, boxHeight: height * 0.62, caps: strip.caps, factor: 0.065))
                } else {
                    itemView(item, in: Zone(labelWidth: contentWidth, alignment: .center, text: text, dim: text,
                                            boxWidth: 0, boxHeight: 0, caps: strip.caps, factor: 0.065))
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, padding)
        .frame(width: width, height: height)
        .background(strip.color)
    }

    private func footerView(_ strip: SlabDesign.Strip, width: CGFloat, inset: CGFloat, height: CGFloat) -> some View {
        let design = design
        let contentWidth = width - 2 * inset
        let padding = inset + contentWidth * 0.03
        let inner = width - 2 * padding
        let text = strip.text ?? design.text, dim = strip.text ?? design.dim
        let plain = strip.items.filter { $0 != .logo }
        let hasLogo = plain.count < strip.items.count
        let zone = Zone(labelWidth: contentWidth, alignment: .leading, text: text, dim: dim,
                        boxWidth: inner * 0.2, boxHeight: height * 0.7,
                        codeWidth: inner * design.codeBox.width, codeHeight: height * design.codeBox.height,
                        caps: strip.caps)
        // The first item at the leading edge, the rest and the logo at the trailing one, so that a wide code
        // keeps the room between them.
        return HStack(spacing: inner * 0.03) {
            if let first = plain.first { itemView(first, in: zone) }
            Spacer(minLength: 0)
            if hasLogo {
                itemView(.logo, in: Zone(labelWidth: contentWidth, alignment: .center, text: text, dim: dim,
                                         boxWidth: inner * 0.2, boxHeight: height * 0.7, caps: strip.caps))
            }
            ForEach(plain.dropFirst(), id: \.self) { itemView($0, in: zone) }
        }
        .padding(.horizontal, padding)
        .frame(width: width, height: height)
        .background(strip.color)
    }
}

// MARK: The pieces, shared by every design

extension SlabView {
    @ViewBuilder
    private func itemView(_ item: SlabDesign.Item, in zone: Zone) -> some View {
        let design = design
        let caps = zone.caps
        // The left lines are in capitals when the design says so (BGS), whatever the strip asks.
        let lineCaps = design.capsLines || caps
        switch item {
        case .yearSet:
            line(yearSetText(caps: lineCaps), in: zone, factor: textSize(item, in: zone, default: 0.04), color: zone.dim)
        case .year:
            if let year = label.year { line(year, in: zone, factor: textSize(item, in: zone, default: 0.04), color: zone.dim, caps: caps) }
        case .set:
            line(Text.name(lineCaps ? label.set.uppercased() : label.set, in: card.language), in: zone, factor: textSize(item, in: zone, default: 0.04), color: zone.text)
        case .name:
            line(Text.name(lineCaps ? label.name.uppercased() : label.name, in: card.language), in: zone, factor: textSize(item, in: zone, default: 0.07), color: zone.text,
                 bold: design.boldName, limit: 2)
        case .number:
            line(label.number, in: zone, factor: textSize(item, in: zone, default: 0.04), color: zone.dim, caps: lineCaps)
        // The card line: the number and the subject in one run of type, as PSA prints them. Only the name carries
        // the card's language; the number stays verbatim.
        case .numberName:
            line(joined(verbatimText("\(label.number) ", caps: lineCaps), nameAttributed(label.name, caps: lineCaps)), in: zone,
                 factor: textSize(item, in: zone, default: 0.07), color: zone.text, bold: design.boldName, limit: 2)
        case .yearSetNumber:
            line(joined(yearSetAttributed(caps: lineCaps), verbatimText(" \(label.number)", caps: lineCaps)), in: zone,
                 factor: textSize(item, in: zone, default: 0.04), color: zone.dim)
        case .gradeTitle:
            if let title = label.gradeTitle {
                line(title, in: zone, factor: textSize(item, in: zone, default: 0.04), color: zone.dim, caps: design.capsTitle || caps)
            }
        case .grade:
            line(label.grade, in: zone, factor: textSize(item, in: zone, default: 0.115), color: zone.text, bold: true, caps: caps)
        case .cert:
            if !compact, let cert = label.cert { line(cert, in: zone, factor: textSize(item, in: zone, default: 0.04), color: zone.dim, caps: caps) }
        case .code:
            if !compact { codeView(in: zone) }
        case .logo:
            logoView(in: zone)
        case .company:
            line(label.company, in: zone, factor: textSize(item, in: zone, default: 0.04), color: zone.dim, caps: caps)
        }
    }

    /// The text size of an item: the zone's own factor, the design's override, or the item's default.
    private func textSize(_ item: SlabDesign.Item, in zone: Zone, default: CGFloat) -> CGFloat {
        zone.factor ?? design.factors[item] ?? `default`
    }

    /// A line of text on the label. The size comes from the label's width, not from Dynamic Type, and a long text
    /// shrinks or wraps instead of breaking the layout. No frame of its own: the column or strip aligns it.
    private func line(_ text: Text, in zone: Zone, factor: CGFloat, color: Color, bold: Bool = false, limit: Int = 1) -> some View {
        text
            .font(.system(size: max(1, zone.labelWidth * factor), weight: bold ? .bold : .regular))
            .foregroundStyle(color)
            .lineLimit(limit)
            .minimumScaleFactor(0.3)
            .multilineTextAlignment(zone.alignment == .center ? .center : zone.alignment == .trailing ? .trailing : .leading)
    }

    /// A line as it is printed, in capitals when the design asks for them.
    private func line(_ text: String, in zone: Zone, factor: CGFloat, color: Color, bold: Bool = false, limit: Int = 1,
                      caps: Bool = false) -> some View {
        line(Text(verbatimText(text, caps: caps)), in: zone, factor: factor, color: color, bold: bold, limit: limit)
    }

    /// The year and the set's name as one line, or the set's name alone when the set has no year. Only the set's
    /// name carries the card's language; the year stays verbatim.
    private func yearSetAttributed(caps: Bool) -> AttributedString {
        let set = nameAttributed(label.set, caps: caps)
        guard let year = label.year else { return set }
        var text = verbatimText("\(year) ", caps: caps)
        text.append(set)
        return text
    }

    private func yearSetText(caps: Bool) -> Text { Text(yearSetAttributed(caps: caps)) }

    /// Two pieces of a line as one text, so that each keeps its own language tag. Composed as attributed strings:
    /// interpolating two Texts would add a localization key of its own, and `+` on Text is deprecated. The card's
    /// language typesets the line, as Text.name does for a name alone.
    private func joined(_ first: AttributedString, _ second: AttributedString) -> Text {
        var joined = first
        joined.append(second)
        let text = Text(joined)
        return CardLabel.tag(card.language).map { text.typesettingLanguage(Locale.Language(identifier: $0)) } ?? text
    }

    /// The card's or the set's name, tagged with the card's language so that VoiceOver says it in it. In capitals
    /// when the design asks: uppercased before the tag, which changes nothing in Japanese or Chinese.
    private func nameAttributed(_ name: String, caps: Bool) -> AttributedString {
        CardLabel.spoken(caps ? name.uppercased() : name, in: card.language)
    }

    /// A year or a number as it is printed, in capitals when the design asks for them.
    private func verbatimText(_ text: String, caps: Bool) -> AttributedString {
        AttributedString(caps ? text.uppercased() : text)
    }

    /// The company's logo, or its name as text in the same place when there is no logo.
    private func logoView(in zone: Zone) -> some View {
        Group {
            if let code = label.design, let image = GradingLogos.image(forCode: code) {
                image.resizable().scaledToFit()
            } else {
                Text(verbatim: zone.caps ? label.company.uppercased() : label.company)
                    .font(.system(size: max(1, zone.labelWidth * (zone.factor ?? 0.05)), weight: .semibold))
                    .foregroundStyle(zone.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
            }
        }
        .frame(maxWidth: zone.boxWidth, maxHeight: zone.boxHeight)
    }
}

// MARK: The code on the label

extension SlabView {
    private enum CodeKind: String, Sendable { case qr, barcode }

    /// One code to draw: what it encodes, in which inks, and at how many pixels, so that the cache keeps one image
    /// per payload and pixel size.
    private struct CodeRequest: Sendable {
        var id: String
        var kind: CodeKind
        var payload: String
        var modules: SlabDesign.Ink
        var background: SlabDesign.Ink
        var pixelWidth = 0
        var pixelHeight = 0
        var scale: CGFloat = 1

        var key: String { "\(id)|\(kind.rawValue)|\(payload)|\(pixelWidth)x\(pixelHeight)@\(scale)" }

        /// The same code for the box it is actually displayed in, in points, at the screen's scale.
        func inBox(_ box: CGSize, scale: CGFloat) -> CodeRequest {
            var request = self
            request.pixelWidth = max(1, Int((box.width * scale).rounded()))
            request.pixelHeight = max(1, Int((box.height * scale).rounded()))
            request.scale = scale
            return request
        }
    }

    @ViewBuilder
    private func codeView(in zone: Zone) -> some View {
        if let base = codeRequest() {
            GeometryReader { geometry in
                let request = base.inBox(geometry.size, scale: displayScale)
                ZStack {
                    if let image = codes[request.key] {
                        // The image is drawn at the pixels it was made at: one image pixel is one screen pixel.
                        Image(uiImage: image).resizable().interpolation(.none)
                            .frame(width: image.size.width, height: image.size.height)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .task(id: request.key) {
                    guard codes[request.key] == nil else { return }
                    let made = await Task.detached(priority: .utility) { Self.makeCode(request) }.value
                    if let made { codes[request.key] = made }
                }
            }
            .frame(width: zone.codeWidth, height: zone.codeHeight)
        }
    }

    /// Nil when there is nothing to encode: no number is ever invented, and the place is left out.
    private func codeRequest() -> CodeRequest? {
        let design = design
        let inks = design.codeInks(for: colorScheme)
        let id = label.design ?? "neutral"
        func request(_ kind: CodeKind, _ payload: String) -> CodeRequest {
            CodeRequest(id: id, kind: kind, payload: payload, modules: inks.0, background: inks.1)
        }
        switch design.code {
        case .none:
            return nil
        case .qr:
            guard let page = label.page else { return nil }
            return request(.qr, page.absoluteString)
        case .barcode:
            guard let cert = label.cert else { return nil }
            return request(.barcode, cert)
        case .automatic:
            if let page = label.page { return request(.qr, page.absoluteString) }
            if let cert = label.cert { return request(.barcode, cert) }
            return nil
        }
    }

    /// Made off the main thread, once for each payload and pixel size, and kept. The image is rendered at the
    /// pixels it is shown at, with a whole number of pixels per module, so that no module is resampled away.
    nonisolated private static func makeCode(_ request: CodeRequest) -> UIImage? {
        let filter = CIFilter(name: request.kind == .qr ? "CIQRCodeGenerator" : "CICode128BarcodeGenerator")
        filter?.setValue(Data(request.payload.utf8), forKey: "inputMessage")
        if request.kind == .qr { filter?.setValue("M", forKey: "inputCorrectionLevel") }
        func ciColor(_ ink: SlabDesign.Ink) -> CIColor {
            CIColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: ink.alpha)
        }
        guard let output = filter?.outputImage else { return nil }
        // The generators draw black on white and take no colors, so their output is used as a mask: the modules
        // take the design's ink and the rest its background, and the code sits on the label in either appearance.
        let extent = output.extent
        let third = CIVector(x: 1.0 / 3, y: 1.0 / 3, z: 1.0 / 3, w: 0)
        let coverage = output.applyingFilter("CIColorInvert").applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": third, "inputGVector": third, "inputBVector": third, "inputAVector": third
        ])
        let colored = CIImage(color: ciColor(request.modules)).cropped(to: extent)
            .applyingFilter("CIBlendWithAlphaMask", parameters: [
                "inputBackgroundImage": CIImage(color: ciColor(request.background)).cropped(to: extent),
                "inputMaskImage": coverage
            ])
        let modules = extent.size
        // A barcode may stretch vertically, so its modules are counted over the width; a QR stays square.
        let modulePx = max(1, floor(request.kind == .qr
            ? min(CGFloat(request.pixelWidth), CGFloat(request.pixelHeight)) / modules.width
            : CGFloat(request.pixelWidth) / modules.width))
        let scaleX = modulePx
        let scaleY = request.kind == .qr ? modulePx : CGFloat(request.pixelHeight) / modules.height
        let scaled = colored
            .transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: image, scale: request.scale, orientation: .up)
    }
}
