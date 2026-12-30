import CardScanner
import Foundation

/// Where things are in trade mode. Fixed by the screen and the text size, so that nothing moves under a finger.
struct TradeLayout: Equatable {
    enum Kind {
        /// The camera is the whole screen, as when scanning, and the lists are in front of it one at a time.
        case phone
        /// The camera above, the two sides beside each other below.
        case stacked
        /// Our side, the camera and theirs.
        case columns
    }

    let kind: Kind
    /// Where the camera picture is on the screen.
    let camera: CGRect
    /// Its size, and what of it nothing covers, relative to the camera.
    let area: GuideArea
    /// On an iPad. Zero on a phone.
    private(set) var balance = CGRect.zero, latest = CGRect.zero, ours = CGRect.zero, theirs = CGRect.zero
    /// On a phone: the panel at the bottom, and a list when it is shown. Zero on an iPad.
    private(set) var panel = CGRect.zero, drawer = CGRect.zero

    init(size: CGSize, insets: Insets, panelHeight: CGFloat, balanceHeight: CGFloat, latestHeight: CGFloat) {
        let left = insets.leading + 16, width = size.width - left - insets.trailing - 16
        let top = insets.top + 6, height = size.height - top - max(insets.bottom, 16)
        let gap: CGFloat = 12
        if size.width >= 960, size.width > size.height {
            kind = .columns
            let middle = min(max((width - 2 * gap) * 0.33, 340), 460), side = (width - 2 * gap - middle) / 2, x = left + side + gap
            ours = CGRect(x: left, y: top, width: side, height: height)
            theirs = CGRect(x: x + middle + gap, y: top, width: side, height: height)
            // With large text the camera still has room for the card.
            let balanceHeight = min(balanceHeight, height * 0.3)
            let latestHeight = min(latestHeight, height - balanceHeight - 20 - min(320, height * 0.45))
            balance = CGRect(x: x, y: top, width: middle, height: balanceHeight)
            camera = CGRect(x: x, y: balance.maxY + 10, width: middle, height: height - balanceHeight - latestHeight - 20)
            latest = CGRect(x: x, y: camera.maxY + 10, width: middle, height: latestHeight)
        } else if size.width >= 640 {
            kind = .stacked
            let upper = min(440, height * 0.42)
            camera = CGRect(x: left, y: top, width: min(upper, width * 0.52), height: upper)
            let x = camera.maxX + gap, beside = left + width - x
            balance = CGRect(x: x, y: top, width: beside, height: min(balanceHeight, upper * 0.7))
            latest = CGRect(x: x, y: balance.maxY + gap, width: beside, height: camera.maxY - balance.maxY - gap)
            let y = camera.maxY + gap, side = (width - gap) / 2
            ours = CGRect(x: left, y: y, width: side, height: top + height - y)
            theirs = CGRect(x: left + side + gap, y: y, width: side, height: top + height - y)
        } else {
            kind = .phone
            let scan = ScanLayout(size: size, insets: insets, panelHeight: panelHeight)
            camera = CGRect(origin: .zero, size: size)
            area = scan.area
            panel = scan.panel
            drawer = CGRect(x: panel.minX, y: insets.top + 58, width: panel.width, height: panel.maxY - insets.top - 58)
            return
        }
        // Room for the buttons at the top.
        area = GuideArea(view: camera.size, clear: CGRect(x: 8, y: 54, width: camera.width - 16, height: camera.height - 62))
    }
}
