import KortopiaKit
import SwiftUI

/// How one company's slab is drawn: its colors, and which texts sit in which column or row of the label.
/// One description per company, found by the company's code, and a neutral one for the rest. The view only draws
/// what this says, so every company shares the same drawing code. A designed company keeps its colors in light and
/// dark mode, because a slab is a physical object; only the neutral design uses the system's colors.
struct SlabDesign {
    /// One piece of the label, drawn by the same code for every design.
    enum Item: Hashable {
        case yearSet, year, set, name, number, yearSetNumber
        case gradeTitle, grade
        case cert, code, logo, company
    }

    /// A column of items, top to bottom.
    struct Column {
        var items: [Item]
        /// Share of the label's width. Nil: what is left, shared with the other columns without a share.
        var width: CGFloat?
        /// Behind the column, over the label's full height (AP's yellow boxes). Nil: the label's own background.
        var background: Color?
        /// The text color in this column, when it is not the design's (black in AP's yellow boxes).
        var text: Color?
        var alignment: HorizontalAlignment

        init(_ items: [Item], width: CGFloat? = nil, background: Color? = nil, text: Color? = nil,
             alignment: HorizontalAlignment = .leading) {
            (self.items, self.width, self.background, self.text, self.alignment) = (items, width, background, text, alignment)
        }
    }

    /// A strip across the top or the bottom of the label, its items left to right.
    struct Strip {
        var color: Color?
        /// The text color in the strip, when it is not the design's.
        var text: Color?
        /// Share of the label's height.
        var height: CGFloat
        var items: [Item]
        /// The text in capitals (CGC's header).
        var caps: Bool

        init(color: Color? = nil, text: Color? = nil, height: CGFloat, items: [Item], caps: Bool = false) {
            (self.color, self.text, self.height, self.items, self.caps) = (color, text, height, items, caps)
        }
    }

    /// The code on the label. `automatic`: a QR of the company's page when there is one, else a barcode of the cert.
    enum Code { case qr, barcode, automatic, none }

    /// Where the logo sits when it is not in a column or a strip: on the label's top edge, over its outline (TAG).
    enum LooseLogo { case labelTopCenter }

    /// An ink of the code image, as components, so that the image can be made off the main thread.
    struct Ink: Sendable {
        var red, green, blue, alpha: CGFloat
        static let black = Ink(red: 0, green: 0, blue: 0, alpha: 1)
        static let white = Ink(red: 1, green: 1, blue: 1, alpha: 1)
    }

    var columns: [Column]
    var header: Strip? = nil
    var footer: Strip? = nil
    /// The label's background: one color, or a gradient with several (BGS's gold).
    var background: [Color]
    var text: Color
    /// Dim text: year+set, number, cert, the grade's title.
    var dim: Color
    /// A frame just inside the label's edge (PSA's red). The width is a share of the label's width.
    var frame: (color: Color, width: CGFloat)? = nil
    /// A thin outline inset in the label's edge (TAG's white). The inset is a share of the label's width.
    var outline: (color: Color, inset: CGFloat)? = nil
    /// A thin vertical line between the columns (CGC's).
    var divider: Color? = nil
    /// A mat around the card inside the case (BGS's white).
    var mat: Color? = nil
    /// The main part of the label shows the card's own picture, blurred and frosted (ACE).
    var frosted = false
    /// Extra space above the columns, as a share of the label's height, for a logo over the top edge (TAG).
    var topInset = 0.0
    /// The logo over the label's edge, and the color of the company's name as text there.
    var looseLogo: (place: LooseLogo, color: Color)? = nil
    var code: Code = .none
    /// The code's modules and background. Nil: black on white.
    var codeInk: (Ink, Ink)? = nil
    /// The left lines in capitals (BGS), the name in bold (PSA, ACE), the grade's title in capitals (CGC).
    var capsLines = false
    var boldName = false
    var capsTitle = false
}

extension SlabDesign {
    /// The designs by the company's code, BGS with its gold panel as the default. The neutral design is for the
    /// companies without one.
    static let all: [String: SlabDesign] = [
        "psa": psa, "cgc": cgc, "bgs": bgs(grade: "9.5"), "tag": tag, "ace": ace, "ap": ap,
    ]

    /// The company codes that have a design of their own.
    static let codes: Set<String> = Set(all.keys)

    /// The design for a grading: the company's own, with BGS's panel colored by its grade, else the neutral one.
    static func design(for grading: Grading, label: SlabLabel) -> SlabDesign {
        guard let code = label.design, let design = all[code] else { return .neutral }
        return code == "bgs" ? bgs(grade: grading.grade) : design
    }

    /// PSA: a red frame around a white label. Year+set and the name left; number, title, grade and cert right;
    /// the barcode bottom left, the logo bottom center.
    static let psa = SlabDesign(
        columns: [
            Column([.yearSet, .name]),
            Column([.number, .gradeTitle, .grade, .cert], alignment: .trailing),
        ],
        footer: Strip(height: 0.16, items: [.code, .logo]),
        background: [rgb(0xFFFFFF)],
        text: rgb(0x111111), dim: rgb(0x555555),
        frame: (color: rgb(0xE8112D), width: 0.025),
        code: .barcode, codeInk: (.black, .white),
        boldName: true
    )

    /// CGC: a black header with the logo and the company's name in caps, a white body. Name, year+set and number
    /// left; the title and grade right of a thin line; the barcode and cert bottom left.
    static let cgc = SlabDesign(
        columns: [
            Column([.name, .yearSet, .number]),
            Column([.gradeTitle, .grade], alignment: .center),
        ],
        header: Strip(color: rgb(0x101010), text: .white, height: 0.2, items: [.logo, .company], caps: true),
        footer: Strip(height: 0.16, items: [.code, .cert]),
        background: [rgb(0xFAFAF8)],
        text: rgb(0x1A1A1A), dim: rgb(0x1A1A1A).opacity(0.72),
        divider: rgb(0xCCCCCC),
        code: .barcode, codeInk: (.black, .white),
        capsTitle: true
    )

    /// BGS: a white panel with the logo at the left, and a metallic panel whose color follows the grade — black
    /// with gold text for a perfect 10, gold with dark text for Pristine 10 and 9.5, silver for the rest. Caps
    /// left, the grade right with its title and the cert beneath, and a white mat around the card. The real
    /// label carries no code on the front (barcode and QR are on the back), so none is drawn.
    static func bgs(grade: String) -> SlabDesign {
        let (panel, text, dim): ([Color], Color, Color) = switch grade {
        case "black-label-10": ([rgb(0x232323), rgb(0x0A0A0A)], rgb(0xE3C56B), rgb(0xE3C56B).opacity(0.8))
        case "pristine-10", "9.5": ([rgb(0xE3C56B), rgb(0xC9A227)], rgb(0x1A1A1A), rgb(0x1A1A1A).opacity(0.75))
        default: ([rgb(0xDCDCDC), rgb(0xB8B8B8)], rgb(0x1A1A1A), rgb(0x1A1A1A).opacity(0.75))
        }
        return SlabDesign(
            columns: [
                Column([.logo], width: 0.22, background: rgb(0xF4F4F2), text: rgb(0x999999), alignment: .center),
                Column([.yearSet, .name, .number]),
                Column([.grade, .gradeTitle, .cert], alignment: .trailing),
            ],
            background: panel,
            text: text, dim: dim,
            mat: rgb(0xF4F4F2),
            capsLines: true
        )
    }

    /// TAG: a black label with a thin white outline, the logo over its top edge. The name and year+set+number left;
    /// the QR, the cert, the grade and its title right.
    static let tag = SlabDesign(
        columns: [
            Column([.name, .yearSetNumber]),
            Column([.code, .cert, .grade, .gradeTitle], alignment: .center),
        ],
        background: [rgb(0x0B0B0B)],
        text: .white, dim: rgb(0xBBBBBB),
        outline: (color: .white, inset: 0.03),
        topInset: 0.05,
        looseLogo: (place: .labelTopCenter, color: .white),
        code: .qr, codeInk: (.white, .black)
    )

    /// ACE: the card's own picture, blurred and frosted, behind year+set, name and number, and the grade top right;
    /// over a white strip with the barcode, the logo and the cert.
    static let ace = SlabDesign(
        columns: [
            Column([.yearSet, .name, .number]),
            Column([.grade, .gradeTitle], alignment: .trailing),
        ],
        footer: Strip(color: .white, height: 0.25, items: [.code, .logo, .cert]),
        background: [rgb(0xFAFAF8)],
        text: rgb(0x111111), dim: rgb(0x111111).opacity(0.7),
        frosted: true,
        code: .barcode, codeInk: (.black, .white),
        boldName: true
    )

    /// AP: a black label with yellow boxes at both sides — cert and QR left, title and grade right — and the year,
    /// name, set and number in yellow between them, with the logo below.
    static let ap = SlabDesign(
        columns: [
            Column([.cert, .code], width: 0.26, background: rgb(0xF2C230), text: rgb(0x141414), alignment: .center),
            Column([.year, .name, .set, .number, .logo], alignment: .center),
            Column([.gradeTitle, .grade], width: 0.26, background: rgb(0xF2C230), text: rgb(0x141414), alignment: .center),
        ],
        background: [rgb(0x141414)],
        text: rgb(0xF2C230), dim: rgb(0xF2C230).opacity(0.85),
        code: .qr, codeInk: (ink(0x141414), ink(0xF2C230))
    )

    /// No design of its own: the system's colors, the company's name as text top left, year+set, name and number
    /// left, the title and grade right, the cert and a code bottom left. A QR of the page when there is one,
    /// else a barcode of the cert.
    static let neutral = SlabDesign(
        columns: [
            Column([.company, .yearSet, .name, .number]),
            Column([.gradeTitle, .grade], alignment: .trailing),
        ],
        footer: Strip(height: 0.16, items: [.cert, .code]),
        background: [Color(.tertiarySystemBackground)],
        text: .primary, dim: .secondary,
        code: .automatic, codeInk: (.black, .white)
    )

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    private static func ink(_ hex: UInt32) -> Ink {
        Ink(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
