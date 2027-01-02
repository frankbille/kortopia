import CoreGraphics
import Testing
@testable import CardScanner

private func line(_ strings: String..., x: Double = 0.05, y: Double = 0.3, width: Double = 0.2) -> CardNumberParser.Line {
    CardNumberParser.Line(strings: strings, box: CGRect(x: x, y: y, width: width, height: 0.3))
}

struct NumberParsing {
    @Test func numberOfSetSize() {
        #expect(CardNumberParser.numbers(in: [line("SVI EN 012/198 *")]).all == ["12/198"])
        #expect(CardNumberParser.numbers(in: [line("203 | 193", "208/193", "203 | 193")]).all == ["203/193", "208/193"])
        #expect(CardNumberParser.numbers(in: [line("HP 120")]).all == [])
    }

    @Test func promoCodeAndNumberInPieces() {
        #expect(CardNumberParser.numbers(in: [line("SVP EN"), line("001", x: 0.3)]).all == ["SVP 1"])
        #expect(CardNumberParser.numbers(in: [line("001", x: 0.3), line("MEP"), line("106", x: 0.6)]).all == ["MEP 1"])
    }

    @Test func promoCodeAndNumberTogether() {
        #expect(CardNumberParser.numbers(in: [line("SVPEN045")]).all == ["SVP 45"])
        #expect(CardNumberParser.numbers(in: [line("SVE EN 002")]).all == ["SVE 2"])
    }

    @Test(arguments: [
        ("4/102 *", "4/102"), ("1/17", "1/17"), ("9/9", "9/9"), ("60a/122", "60a/122"), ("050b / 147", "50b/147"),
        ("TG01/TG30", "TG1/TG30"), ("GG05/GG70", "GG5/GG70"), ("SV1/SV94", "SV1/SV94"), ("SV001 / SV122", "SV1/SV122"),
        ("RC1/RC25", "RC1/RC25"), ("H1/H32", "H1/H32"), ("SL1 *", "SL1"), ("SH4", "SH4"), ("AR1", "AR1"), ("RT6", "RT6"),
        ("SWSH001", "SWSH 1"), ("SM01", "SM 1"), ("SM 30a", "SM 30a"), ("XY124", "XY 124"), ("BW01", "BW 1"),
        ("HGSS10", "HGSS 10"), ("DP01", "DP 1"), ("012/SV-P", "12/SV-P"), ("208/M-P", "208/M-P"), ("001/SM-P", "1/SM-P"),
    ])
    func otherFormats(text: String, number: String) {
        #expect(CardNumberParser.numbers(in: [line(text)]).all == [number])
    }

    @Test(arguments: [
        ("2607/07", ["2607/7", "2607"]), ("0103/09", ["103/9", "103"]), ("0103/15", ["103/15", "103"]),
    ])
    func gemPackNumbers(text: String, numbers: [String]) {
        #expect(CardNumberParser.numbers(in: [line(text)]).all == numbers)
    }

    @Test func promoNumberWhoseCodeStartsWithDigits() {
        // "30th" starts with digits, but the after-guard refuses "th", so only the promo number is read.
        #expect(CardNumberParser.numbers(in: [line("001/30th-P")]).all == ["1/30th-P"])
    }

    /// The after-guard refuses only a digit and "th", not every letter, as on main.
    @Test func lettersAfterTheNumberAreRead() {
        #expect(CardNumberParser.numbers(in: [line("012/198RR")]).all == ["12/198"])
        #expect(CardNumberParser.numbers(in: [line("060/078C")]).all == ["60/78"])
    }

    @Test func gemPackNumbersAreMarked() {
        let read = CardNumberParser.numbers(in: [line("2607/07")])
        #expect(read.all == ["2607/7", "2607"])
        #expect(read.gemPack == ["2607/7", "2607"])
        // A normal number is not marked.
        #expect(CardNumberParser.numbers(in: [line("12/198")]).gemPack == [])
    }

    @Test(arguments: [
        "1234/198", "A4/102", "4/1020", "1.5/102", "TG01/GG30", "ASH4", "SH4/102", "DPBP#522", "SM1", "XY12345", "Lv. 44 #146",
        "©2011 Pokémon", "2026", "2026-01-15", "©2026 Pokémon", "12345/07",
    ])
    func notANumber(text: String) {
        #expect(CardNumberParser.numbers(in: [line(text)]).all == [])
    }

    @Test func onlyANumberToTheRightOnTheSameLine() {
        #expect(CardNumberParser.numbers(in: [line("SVP EN", x: 0.4), line("001", x: 0.05)]).all == [])
        #expect(CardNumberParser.numbers(in: [line("SVP EN"), line("001", x: 0.3, y: 0.7)]).all == [])
        #expect(CardNumberParser.numbers(in: [line("SVP EN"), line("045/198", x: 0.3)]).all == ["45/198"])
    }
}

struct Geometry {
    let portrait = CGSize(width: 1080, height: 1920), landscape = CGSize(width: 1920, height: 1080)

    private func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
    }

    @Test func portraitGuideIsThePrototypes() {
        let w = 1080 * 0.72, h = w / (63.0 / 88.0)
        #expect(near(CardGeometry.guide(in: portrait), CGRect(x: (1080 - w) / 2, y: (1920 - h) / 2 + 1920 * 0.06, width: w, height: h)))
    }

    /// View size and the part of it that nothing covers: phones with the panel below, iPads with it below or beside.
    @Test(arguments: [
        (CGSize(width: 402, height: 874), CGRect(x: 0, y: 120, width: 402, height: 447)),
        (CGSize(width: 375, height: 667), CGRect(x: 0, y: 78, width: 375, height: 290)),
        (CGSize(width: 1032, height: 1376), CGRect(x: 0, y: 130, width: 1032, height: 940)),
        (CGSize(width: 1376, height: 1032), CGRect(x: 0, y: 130, width: 976, height: 880)),
    ])
    func guideFillsTheClearPart(view: CGSize, clear: CGRect) {
        let frame = view.width > view.height ? landscape : portrait
        let guide = CardGeometry.guide(in: frame, view: view, clear: clear)
        #expect(CGRect(origin: .zero, size: frame).contains(guide))
        let shown = CardGeometry.viewRect(for: guide, frame: frame, view: view)
        #expect(clear.insetBy(dx: -0.01, dy: -0.01).contains(shown))
        #expect(abs(shown.midX - clear.midX) < 0.01 && abs(shown.midY - clear.midY) < 0.01)
        #expect(abs(guide.width / guide.height - CardGeometry.aspect) < 0.001)
        // As large as it can be: it reaches the margins, or the widest a portrait frame allows.
        let filled = max(shown.width / clear.width, shown.height / clear.height)
        #expect(filled > 0.955 || (frame == portrait && abs(guide.width - 0.72 * frame.width) < 0.01))
    }

    @Test func aPortraitGuideIsNeverWiderThanTheDefault() {
        let view = CGSize(width: 1080, height: 1920)
        let guide = CardGeometry.guide(in: portrait, view: view, clear: CGRect(origin: .zero, size: view))
        #expect(abs(guide.width - CardGeometry.guide(in: portrait).width) < 0.01)
    }

    @Test func landscapeDefaultFitsTheFrame() {
        #expect(CGRect(origin: .zero, size: landscape).contains(CardGeometry.guide(in: landscape)))
    }

    @Test func visibleRectAndViewRect() {
        let view = CGSize(width: 540, height: 540)
        #expect(CardGeometry.visibleRect(frame: portrait, view: view) == CGRect(x: 0, y: 420, width: 1080, height: 1080))
        // Frame coordinates count from the bottom, view coordinates from the top.
        #expect(CardGeometry.viewRect(for: CGRect(x: 100, y: 1300, width: 200, height: 100), frame: portrait, view: view)
            == CGRect(x: 50, y: 50, width: 100, height: 50))
    }
}
