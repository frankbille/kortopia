import Foundation

/// Launch arguments: `-preview` shows built-in sample data and no server, with card pictures from `-pictures <folder>` on the Mac, and in DEBUG builds `-screen <name>` reaches a screen without tapping,
/// `-card <id>` (such as base1-4) picks the sample card that `scan`, `card` and `choose-preview` show, `-frames <file or folder>` scans
/// JPEG frames from the Mac instead of the camera, and `-add YES` adds every card that is found, and the one in `choose-preview`.
/// `found-preview` is the larger view of the card that `scan` shows, with `-add YES` after adding it once.
/// `set` opens a set of the portfolio, `-set <id after the language>` (without it sv03.5); `set-card` also the preview of a card
/// that is missing from it, `-card <id>` (without it sv03.5-151); `set-unknown` the set as if the card list didn't have it.
/// `-history <days>` is how many days the sample portfolio is old, 365 without it: 1 is the first day, 0 without any day from the server.
/// `conditions` is the conditions of a sample card with several copies, `condition-help` the card screen with the help about them.
/// `sign-in-again` is the portfolio when the session has ended, `first-sync` before the cards have come, and `no-answer` when they can't.
/// Screens: scan, found-preview, choose, choose-preview, choose-many, looking, unknown-set, recent, denied, portfolio, set, set-card,
/// set-unknown, card, conditions, condition-help, portfolio-empty, database-error, address, providers, no-user, settings, sign-in-again, first-sync, no-answer.
enum DebugLaunch {
    static let preview = ProcessInfo.processInfo.arguments.contains("-preview")
    static let screen = value("screen")
    static let card = value("card")
    static let set = value("set")
    static let frames = value("frames")
    static let pictures = value("pictures")
    static let history = value("history").flatMap { Int($0) } ?? 365
    static let add = value("add") != nil

    private static func value(_ name: String) -> String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: name)
        #else
        nil
        #endif
    }
}
