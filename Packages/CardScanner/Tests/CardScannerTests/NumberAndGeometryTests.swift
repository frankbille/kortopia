import CoreGraphics
import Testing
@testable import CardScanner

private func line(_ strings: String..., x: Double = 0.05, y: Double = 0.3, width: Double = 0.2) -> CardNumberParser.Line {
    CardNumberParser.Line(strings: strings, box: CGRect(x: x, y: y, width: width, height: 0.3))
}

struct NumberParsing {
    @Test func numberOfSetSize() {
        #expect(CardNumberParser.numbers(in: [line("SVI EN 012/198 *")]) == ["12/198"])
        #expect(CardNumberParser.numbers(in: [line("203 | 193", "208/193", "203 | 193")]) == ["203/193", "208/193"])
        #expect(CardNumberParser.numbers(in: [line("HP 120")]) == [])
    }

    @Test func promoCodeAndNumberInPieces() {
        #expect(CardNumberParser.numbers(in: [line("SVP EN"), line("001", x: 0.3)]) == ["SVP 1"])
        #expect(CardNumberParser.numbers(in: [line("001", x: 0.3), line("MEP"), line("106", x: 0.6)]) == ["MEP 1"])
    }

    @Test func promoCodeAndNumberTogether() {
        #expect(CardNumberParser.numbers(in: [line("SVPEN045")]) == ["SVP 45"])
        #expect(CardNumberParser.numbers(in: [line("SVE EN 002")]) == ["SVE 2"])
    }

    @Test func onlyANumberToTheRightOnTheSameLine() {
        #expect(CardNumberParser.numbers(in: [line("SVP EN", x: 0.4), line("001", x: 0.05)]) == [])
        #expect(CardNumberParser.numbers(in: [line("SVP EN"), line("001", x: 0.3, y: 0.7)]) == [])
        #expect(CardNumberParser.numbers(in: [line("SVP EN"), line("045/198", x: 0.3)]) == ["45/198"])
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

    @Test(arguments: [CGSize(width: 393, height: 852), CGSize(width: 440, height: 956), CGSize(width: 393, height: 750)])
    func phoneScreensKeepIt(view: CGSize) {
        let visible = CardGeometry.visibleRect(frame: portrait, view: view)
        #expect(CardGeometry.guide(in: portrait, visible: visible) == CardGeometry.guide(in: portrait))
    }

    @Test(arguments: [
        (CGSize(width: 1080, height: 1920), CGSize(width: 820, height: 1180 / 2)),  // half-height split view
        (CGSize(width: 1920, height: 1080), CGSize(width: 1180, height: 820)),      // iPad landscape
        (CGSize(width: 1920, height: 1080), CGSize(width: 375, height: 820)),       // narrow split view
    ])
    func elsewhereTheLargestCentredCard(frame: CGSize, view: CGSize) {
        let visible = CardGeometry.visibleRect(frame: frame, view: view), g = CardGeometry.guide(in: frame, visible: visible)
        #expect(visible.contains(g))
        #expect(abs(g.midX - visible.midX) < 0.01 && abs(g.midY - visible.midY) < 0.01)
        #expect(abs(g.width / g.height - CardGeometry.aspect) < 0.001)
        #expect(abs(max(g.width / visible.width, g.height / visible.height) - 0.88) < 0.001)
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
