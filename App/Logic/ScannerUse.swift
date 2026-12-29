import Foundation

/// When the scanner and the camera run.
struct ScannerUse: Equatable {
    /// What is in front of the scan screen.
    enum Cover {
        case none
        /// On its way out: the user is coming back.
        case leaving
        case covered
    }

    enum App {
        case active
        /// Behind something of the system's, such as Control Center.
        case inactive
        case background
        /// On its way from the background to the user.
        case returning
    }

    enum Camera {
        case on
        /// Off after `delay`, unless the user is back before that.
        case offSoon
        case off
    }

    /// Long enough for a look at a choice or at the scanned cards, after which the camera is still running.
    static let delay: TimeInterval = 10

    /// The Scan tab is showing.
    var visible = true
    var cover = Cover.none
    var app = App.active

    /// Only what the user sees through the scanner is scanned.
    var scans: Bool { visible && cover == .none && app == .active }

    var camera: Camera {
        if app == .background { return .off }
        // Already while the user is on the way back, so that the picture is there when they arrive.
        return visible && cover != .covered && app != .inactive ? .on : .offSoon
    }

    /// Whether the torch stays as the user set it. It is only lit while the camera runs.
    var keepsTorch: Bool { visible && app != .background }
}
