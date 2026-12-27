import Foundation

/// Launch arguments: `-preview` shows built-in sample data, and in DEBUG builds `-screen <name>` reaches a screen without tapping.
/// Names: scan, portfolio.
enum DebugLaunch {
    static let preview = ProcessInfo.processInfo.arguments.contains("-preview")

    static let screen: String? = {
        #if DEBUG
        UserDefaults.standard.string(forKey: "screen")
        #else
        nil
        #endif
    }()
}
