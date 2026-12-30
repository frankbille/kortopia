import CardScanner
import Foundation
import Testing
@testable import AppLogic

struct TradeLayoutTests {
    nonisolated struct Screen: CustomTestStringConvertible, Sendable {
        let width, height: CGFloat
        let kind: TradeLayout.Kind
        /// Of an iPad that has the whole screen.
        var full = false
        var size: CGSize { CGSize(width: width, height: height) }
        var testDescription: String { "\(Int(width)) x \(Int(height))" }
        var insets: Insets {
            switch (width, height) {
            case (375, 667): Insets(top: 20, leading: 0, bottom: 49, trailing: 0)
            case (402, 874): Insets(top: 62, leading: 0, bottom: 83, trailing: 0)
            default: Insets(top: 32, leading: 0, bottom: 20, trailing: 0)
            }
        }
    }

    nonisolated static let screens = [
        Screen(width: 375, height: 667, kind: .phone), Screen(width: 402, height: 874, kind: .phone),
        Screen(width: 590, height: 820, kind: .phone),
        Screen(width: 1180, height: 820, kind: .columns, full: true), Screen(width: 820, height: 1180, kind: .stacked, full: true),
        Screen(width: 1133, height: 744, kind: .columns, full: true), Screen(width: 744, height: 1133, kind: .stacked, full: true),
        Screen(width: 1376, height: 1032, kind: .columns, full: true), Screen(width: 688, height: 1032, kind: .stacked),
        Screen(width: 1000, height: 500, kind: .columns),
    ]

    /// With the usual text size and with a large one.
    @Test(arguments: screens, [(CGFloat(110), CGFloat(230)), (220, 420)])
    func everythingFits(screen: Screen, heights: (balance: CGFloat, latest: CGFloat)) {
        let layout = TradeLayout(size: screen.size, insets: screen.insets, panelHeight: 220, balanceHeight: heights.balance,
                                 latestHeight: heights.latest)
        #expect(layout.kind == screen.kind)
        let bounds = CGRect(origin: .zero, size: screen.size)
        let parts = layout.kind == .phone ? [layout.panel, layout.drawer] : [layout.camera, layout.balance, layout.latest, layout.ours, layout.theirs]
        for part in parts + [layout.camera] {
            #expect(part.width > 0 && part.height > 0 && bounds.contains(part))
        }
        if layout.kind != .phone {
            for (index, part) in parts.enumerated() {
                for other in parts.dropFirst(index + 1) { #expect(!part.intersects(other)) }
            }
        }
        #expect(layout.area.view == layout.camera.size)
        #expect(layout.area.clear.width > 0 && layout.area.clear.height > 0 && CGRect(origin: .zero, size: layout.camera.size).contains(layout.area.clear))
        let frame = screen.width > screen.height ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920)
        if screen.full { #expect(layout.area.guide(in: frame).width >= 590) }
        if layout.kind == .phone {
            let scan = ScanLayout(size: screen.size, insets: screen.insets, panelHeight: 220)
            #expect(layout.area == scan.area && layout.panel == scan.panel)
            #expect(layout.drawer.minY == screen.insets.top + 58 && layout.drawer.maxY == scan.panel.maxY)
        }
    }
}
