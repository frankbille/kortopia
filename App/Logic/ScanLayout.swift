import CardScanner
import Foundation

/// The room at each side of the screen that belongs to the system.
struct Insets: Equatable {
    var top, leading, bottom, trailing: CGFloat
}

/// Where the panel goes and what is left for the card: below on a tall screen, beside on a wide one.
/// Fixed by the screen, so that the guide never moves while scanning.
struct ScanLayout {
    let panel: CGRect
    let area: GuideArea

    init(size: CGSize, insets: Insets, panelHeight: CGFloat) {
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
