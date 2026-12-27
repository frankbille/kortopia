import Foundation

/// Launch arguments: `-preview` shows built-in sample data, and in DEBUG builds `-screen <name>` reaches a screen without tapping,
/// `-card <id>` (such as base1-4) picks the sample card that `scan`, `card` and `choose-preview` show, `-frames <file or folder>` scans
/// JPEG frames from the Mac instead of the camera, and `-add YES` adds every card that is found, and the one in `choose-preview`.
/// Screens: scan, choose, choose-preview, choose-many, looking, unknown-set, recent, denied, portfolio, card, portfolio-empty, database-error.
enum DebugLaunch {
    static let preview = ProcessInfo.processInfo.arguments.contains("-preview")
    static let screen = value("screen")
    static let card = value("card")
    static let frames = value("frames")
    static let add = value("add") != nil

    private static func value(_ name: String) -> String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: name)
        #else
        nil
        #endif
    }
}
