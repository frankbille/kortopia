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
        /// The largest the code image or the logo may be.
        var boxWidth: CGFloat
        var boxHeight: CGFloat
        /// The text in capitals, whatever the design says.
        var caps = false
        /// A text size of its own, instead of the item's (the company's name in CGC's header).
        var factor: CGFloat? = nil
    }

    private var yearSet: String { label.year.map { "\($0) \(label.set)" } ?? label.set }
}

// MARK: The case

extension SlabView {
    private func caseView(in size: CGSize) -> some View {
        let (w, h) = (size.width, size.height)
        let design = design
        let corner = w * 0.05
        let top = h * 0.06, labelH = h * 0.19, gap = h * 0.05
        let labelInset = w * 0.04, labelW = w - 2 * labelInset
        let cardW = w * 0.8, cardH = cardW / CardGeometry.aspect
        let cardY = top + labelH + gap + (h - top - labelH - gap - h * 0.035 - cardH) / 2
        let cardX = (w - cardW) / 2
        let seam = w * 0.015
        let frameW = design.frame.map { labelW * $0.width } ?? 0
        let outlineInset = design.outline.map { labelW * $0.inset } ?? 0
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
            // The card's picture, in the case.
            CardImageView(card, size: compact ? .small : .large, standinText: !compact)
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
            // The logo outside the label (BGS) or over its top edge (TAG).
            if let loose = design.looseLogo {
                looseLogoView(loose, labelWidth: labelW, labelHeight: labelH, top: top,
                              labelInset: labelInset, outlineInset: outlineInset)
            }
        }
    }

    @ViewBuilder
    private func looseLogoView(_ loose: (place: SlabDesign.LooseLogo, color: Color), labelWidth: CGFloat, labelHeight: CGFloat,
                               top: CGFloat, labelInset: CGFloat, outlineInset: CGFloat) -> some View {
        switch loose.place {
        case .labelTopCenter:
            // Over the label's top edge, so that it covers the outline but not the first line.
            logoView(in: Zone(labelWidth: labelWidth, alignment: .center,
                              text: loose.color, dim: loose.color, boxWidth: labelWidth * 0.4, boxHeight: labelHeight * 0.14))
                .frame(width: labelWidth, alignment: .center)
                .offset(x: labelInset, y: top + outlineInset * 0.5 - labelHeight * 0.07)
        }
    }
}

// MARK: The label

extension SlabView {
    private func labelView(width: CGFloat, height: CGFloat, frameWidth: CGFloat, outlineInset: CGFloat) -> some View {
        let design = design
        let inset = max(frameWidth, outlineInset)
        let contentH = height - 2 * inset
        let headerH = design.header.map { contentH * $0.height } ?? 0
        let footerH = design.footer.map { contentH * $0.height } ?? 0
        let topInsetH = contentH * design.topInset
        let mainH = contentH - headerH - footerH - topInsetH
        return VStack(spacing: 0) {
            if let header = design.header {
                headerView(header, width: width, height: headerH)
            }
            mainView(width: width, height: mainH)
                .padding(.top, topInsetH)
            if let footer = design.footer {
                footerView(footer, width: width, height: footerH)
            }
        }
        .padding(inset)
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

    /// The card's own picture, scaled to cover, blurred and frosted (ACE's art zone).
    private func frostedArt() -> some View {
        GeometryReader { geometry in
            let aspect = CardGeometry.aspect
            let coverW = max(geometry.size.width, geometry.size.height * aspect) * 1.2
            ZStack {
                CardImageView(card, size: compact ? .small : .large, standinText: !compact)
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
        let zone = Zone(labelWidth: labelWidth, alignment: column.alignment,
                        text: column.text ?? design.text, dim: column.text ?? design.dim,
                        boxWidth: width * 0.8, boxHeight: height * 0.2)
        return VStack(alignment: column.alignment, spacing: height * 0.02) {
            ForEach(column.items, id: \.self) { item in
                itemView(item, in: zone)
            }
        }
        .padding(.horizontal, inset)
        .padding(.vertical, height * 0.05)
        .frame(minWidth: width, maxWidth: width, maxHeight: .infinity,
               alignment: Alignment(horizontal: column.alignment, vertical: .top))
        .background(column.background)
    }

    private func headerView(_ strip: SlabDesign.Strip, width: CGFloat, height: CGFloat) -> some View {
        let design = design
        let text = strip.text ?? design.text
        // The company's name once: beside the logo when there is one, alone in its place when there is not.
        let hasLogo = label.design.flatMap { GradingLogos.image(forCode: $0) } != nil
        return HStack(spacing: width * 0.025) {
            itemView(.logo, in: Zone(labelWidth: width, alignment: .leading, text: text, dim: text,
                                     boxWidth: width * 0.16, boxHeight: height * 0.62, caps: strip.caps, factor: 0.055))
            if hasLogo {
                itemView(.company, in: Zone(labelWidth: width, alignment: .center, text: text, dim: text,
                                            boxWidth: 0, boxHeight: 0, caps: strip.caps, factor: 0.055))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, width * 0.03)
        .frame(width: width, height: height)
        .background(strip.color)
    }

    private func footerView(_ strip: SlabDesign.Strip, width: CGFloat, height: CGFloat) -> some View {
        let design = design
        let text = strip.text ?? design.text, dim = strip.text ?? design.dim
        let plain = strip.items.filter { $0 != .logo }
        let hasLogo = plain.count < strip.items.count
        let zone = Zone(labelWidth: width, alignment: .leading, text: text, dim: dim,
                        boxWidth: width * 0.2, boxHeight: height * 0.7, caps: strip.caps)
        return ZStack(alignment: .leading) {
            HStack(spacing: width * 0.03) {
                if hasLogo {
                    if let first = plain.first { itemView(first, in: zone) }
                    Spacer(minLength: 0)
                    ForEach(plain.dropFirst(), id: \.self) { itemView($0, in: zone) }
                } else {
                    ForEach(plain, id: \.self) { itemView($0, in: zone) }
                    Spacer(minLength: 0)
                }
            }
            if hasLogo {
                itemView(.logo, in: Zone(labelWidth: width, alignment: .center, text: text, dim: dim,
                                         boxWidth: width * 0.2, boxHeight: height * 0.7, caps: strip.caps))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(.horizontal, width * 0.03)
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
        switch item {
        case .yearSet:
            line(yearSet, in: zone, factor: zone.factor ?? 0.028, color: zone.dim, caps: design.capsLines || caps)
        case .year:
            if let year = label.year { line(year, in: zone, factor: zone.factor ?? 0.028, color: zone.dim, caps: caps) }
        case .set:
            line(label.set, in: zone, factor: zone.factor ?? 0.028, color: zone.text, caps: design.capsLines || caps)
        case .name:
            line(label.name, in: zone, factor: zone.factor ?? 0.05, color: zone.text, bold: design.boldName, limit: 2,
                 caps: design.capsLines || caps)
        case .number:
            line(label.number, in: zone, factor: zone.factor ?? 0.028, color: zone.dim, caps: design.capsLines || caps)
        case .yearSetNumber:
            line("\(yearSet) \(label.number)", in: zone, factor: zone.factor ?? 0.028, color: zone.dim,
                 caps: design.capsLines || caps)
        case .gradeTitle:
            if let title = label.gradeTitle {
                line(title, in: zone, factor: zone.factor ?? 0.028, color: zone.dim, caps: design.capsTitle || caps)
            }
        case .grade:
            line(label.grade, in: zone, factor: zone.factor ?? 0.075, color: zone.text, bold: true, caps: caps)
        case .cert:
            if !compact, let cert = label.cert { line(cert, in: zone, factor: zone.factor ?? 0.028, color: zone.dim, caps: caps) }
        case .code:
            if !compact { codeView(in: zone) }
        case .logo:
            logoView(in: zone)
        case .company:
            line(label.company, in: zone, factor: zone.factor ?? 0.028, color: zone.dim, caps: caps)
        }
    }

    /// A line of text on the label. The size comes from the label's width, not from Dynamic Type, and a long text
    /// shrinks or wraps instead of breaking the layout. No frame of its own: the column or strip aligns it.
    private func line(_ text: String, in zone: Zone, factor: CGFloat, color: Color, bold: Bool = false, limit: Int = 1,
                      caps: Bool = false) -> some View {
        Text(verbatim: caps ? text.uppercased() : text)
            .font(.system(size: max(1, zone.labelWidth * factor), weight: bold ? .bold : .regular))
            .foregroundStyle(color)
            .lineLimit(limit)
            .minimumScaleFactor(0.3)
            .multilineTextAlignment(zone.alignment == .center ? .center : zone.alignment == .trailing ? .trailing : .leading)
    }

    /// The company's logo, or its name as text in the same place when there is no logo.
    private func logoView(in zone: Zone) -> some View {
        Group {
            if let code = label.design, let image = GradingLogos.image(forCode: code) {
                image.resizable().scaledToFit()
            } else {
                Text(verbatim: zone.caps ? label.company.uppercased() : label.company)
                    .font(.system(size: max(1, zone.labelWidth * (zone.factor ?? 0.04)), weight: .semibold))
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

    private struct CodeRequest: Sendable {
        var key: String
        var kind: CodeKind
        var payload: String
        var modules: SlabDesign.Ink
        var background: SlabDesign.Ink
        var width: CGFloat
        var height: CGFloat
    }

    @ViewBuilder
    private func codeView(in zone: Zone) -> some View {
        if let request = codeRequest(in: zone) {
            Group {
                if let image = codes[request.key] {
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit()
                } else {
                    Color.clear
                }
            }
            .frame(width: request.width, height: request.height)
            .task(id: request.key) {
                guard codes[request.key] == nil else { return }
                let made = await Task.detached(priority: .utility) { Self.makeCode(request) }.value
                if let made { codes[request.key] = made }
            }
        }
    }

    /// Nil when there is nothing to encode: no number is ever invented, and the place is left out.
    private func codeRequest(in zone: Zone) -> CodeRequest? {
        let design = design
        let inks = design.codeInk ?? (.black, .white)
        let id = label.design ?? "neutral"
        func request(_ kind: CodeKind, _ payload: String) -> CodeRequest {
            var request = CodeRequest(key: "\(id)|\(kind.rawValue)|\(payload)", kind: kind, payload: payload,
                                      modules: inks.0, background: inks.1, width: zone.boxWidth, height: zone.boxHeight)
            if kind == .qr {
                let side = min(zone.boxWidth, zone.boxHeight)
                (request.width, request.height) = (side, side)
            }
            return request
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

    /// Made off the main thread, once for each payload, and kept. Whole-number scaling keeps the modules crisp.
    nonisolated private static func makeCode(_ request: CodeRequest) -> UIImage? {
        let filter = CIFilter(name: request.kind == .qr ? "CIQRCodeGenerator" : "CICode128BarcodeGenerator")
        filter?.setValue(Data(request.payload.utf8), forKey: "inputMessage")
        if request.kind == .qr { filter?.setValue("M", forKey: "inputCorrectionLevel") }
        func ciColor(_ ink: SlabDesign.Ink) -> CIColor {
            CIColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: ink.alpha)
        }
        if filter?.inputKeys.contains("inputColor0") == true { filter?.setValue(ciColor(request.modules), forKey: "inputColor0") }
        if filter?.inputKeys.contains("inputColor1") == true { filter?.setValue(ciColor(request.background), forKey: "inputColor1") }
        guard let output = filter?.outputImage else { return nil }
        let scale = max(1, (240 / min(output.extent.width, output.extent.height)).rounded())
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
