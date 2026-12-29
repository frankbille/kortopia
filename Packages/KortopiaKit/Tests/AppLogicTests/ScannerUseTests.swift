import Testing
@testable import AppLogic

struct ScannerUseTests {
    @Test func scansAndFilmsWhenNothingIsInFront() {
        let use = ScannerUse()
        #expect(use.scans)
        #expect(use.camera == .on)
        #expect(use.keepsTorch)
    }

    @Test(arguments: [
        ScannerUse(visible: false),
        ScannerUse(cover: .covered),
        ScannerUse(app: .inactive),
        ScannerUse(visible: false, cover: .covered, app: .inactive),
    ])
    func aShortLookAwayKeepsTheCamera(use: ScannerUse) {
        #expect(!use.scans)
        #expect(use.camera == .offSoon)
    }

    @Test(arguments: [true, false], [ScannerUse.Cover.none, .leaving, .covered])
    func nothingRunsInTheBackground(visible: Bool, cover: ScannerUse.Cover) {
        let use = ScannerUse(visible: visible, cover: cover, app: .background)
        #expect(!use.scans)
        #expect(use.camera == .off)
        #expect(!use.keepsTorch)
    }

    /// The camera takes a moment, and a card must not be scanned before the user sees the scanner again.
    @Test func comingBackStartsTheCameraBeforeTheScanning() {
        let use = ScannerUse(cover: .leaving)
        #expect(!use.scans)
        #expect(use.camera == .on)
    }

    @Test func comingFromTheBackgroundStartsTheCameraBeforeTheScanning() {
        #expect(!ScannerUse(app: .returning).scans)
        #expect(ScannerUse(app: .returning).camera == .on)
        #expect(ScannerUse(visible: false, app: .returning).camera == .offSoon)
        #expect(ScannerUse(cover: .covered, app: .returning).camera == .offSoon)
    }

    /// Something can close on the other tab too, or while the app is behind Control Center.
    @Test(arguments: [ScannerUse(visible: false, cover: .leaving), ScannerUse(cover: .leaving, app: .inactive)])
    func onlyComingBackToTheScannerStartsTheCamera(use: ScannerUse) {
        #expect(use.camera == .offSoon)
    }

    /// The torch comes back with the camera after a look at something, but not after leaving the scanner.
    @Test func theTorchStaysSetBehindACover() {
        #expect(ScannerUse(cover: .covered).keepsTorch)
        #expect(ScannerUse(app: .inactive).keepsTorch)
        #expect(!ScannerUse(visible: false).keepsTorch)
    }
}
