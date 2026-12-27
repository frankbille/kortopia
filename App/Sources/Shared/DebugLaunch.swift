import Foundation

/// Launch arguments: `-preview` shows built-in sample data, and in DEBUG builds `-screen <name>` reaches a screen without tapping,
/// `-frames <file or folder>` scans JPEG frames from the Mac instead of the camera, and `-add YES` adds every card that is found.
/// Screens: scan, choose, looking, unknown-set, recent, denied, portfolio, card, portfolio-empty, database-error.
enum DebugLaunch {
    static let preview = ProcessInfo.processInfo.arguments.contains("-preview")
    static let screen = value("screen")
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
