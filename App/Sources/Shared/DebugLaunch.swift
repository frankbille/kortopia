import Foundation

/// Launch arguments: `-preview` shows built-in sample data and no server, with card pictures from `-pictures <folder>` on the Mac, and in DEBUG builds `-screen <name>` reaches a screen without tapping,
/// `-card <id>` (such as base1-4) picks the sample card that `scan`, `card` and `choose-preview` show, `-frames <file or folder>` scans
/// JPEG frames from the Mac instead of the camera, and `-add YES` adds every card that is found, and the one in `choose-preview`.
/// `found-preview` is the larger view of the card that `scan` shows, with `-add YES` after adding it once.
/// `trade` is trade mode with `-trade <n>` cards on each side (without it 4, 0 none), scanned as the recogniser would, the last one on the
/// other side. `trade-list` is a phone's list of that side, `trade-card` our first card opened (`-card <id>` another), `trade-choose` the
/// question in trade mode, `trade-removed` right after a card was removed. `trade-done` is the overview of what finishing does,
/// `trade-attention` the same with cards of ours that aren't in the portfolio, in another version and in another condition, `trade-finished`
/// after confirming, `trade-undo` that closed again, and `trade-changed` the overview after the portfolio changed behind it. Without `-preview` it turns the mode on with the user's own
/// comparison, and `-card <id,id>` scans those cards.
/// `-avatar YES` gives the sample user a picture, drawn in code; without it they have their letter.
/// `set` opens a set of the portfolio, `-set <id after the language>` (without it sv03.5); `set-card` also the preview of a card
/// of it, `-card <id>` (without it sv03.5-151, which is missing); `set-unknown` the set as if the card list didn't have it.
/// `currency` is the settings with the list of currencies. `-rates none` is as before any exchange rates have come, and `-currency <code>`
/// (such as USD) is the currency that has been chosen: the app reads it as it reads the saved choice.
/// `-history <days>` is how many days the server has values for, 500 without it: 1 is only today, 0 none.
/// `condition-help` is the card screen with the help about the conditions.
/// `grading` is the card screen with the sheet about grading open on the first copy of `-card` that isn't graded, and `-grade psa/9/00000123` chosen
/// in it, of which the later parts can be left out. `grading-edit` is that of the first graded copy, `grading-help` with the help open, and
/// `grading-code` with the reader of the label over it, to which `-code <text>` is given as a QR code and `-shopcode <text>` as an EAN one.
/// `-camera denied` is as when the camera isn't allowed.
/// On the card screen, `-copy <n>` shows the copy of the n-th line (0 first) in the large picture, and `-no-logos` draws the company's
/// name as text where its logo would be, also when logos are built into the app.
/// `sign-in-again` is the portfolio when the session has ended, `first-sync` before the cards have come, and `no-answer` when they can't.
/// `fetching` is the scanner before its cards have come, of which `-share <0 to 1>` is there, `fetching-no-answer` when they can't come,
/// and `other-language` a card in a language that has none like it, `other-language-coming` while those are still being fetched,
/// `other-language-no-answer` when they can't come. `unknown-set-coming` and `unknown-set-no-answer` are the same of a number from no set.
/// `known-picture` is a card in Simplified Chinese whose picture other languages have, `known-picture-preview` with one of them open
/// (`-card <id>` another), `known-picture-english` one written with Latin letters, and `known-picture-unread` one whose text can't be read. `trade-known-picture` and
/// `trade-unknown-set-no-answer` are two of these in trade mode.
/// Ids can begin with a language, as in `-card ja/SV2a-025` and `-set ja/SV2a`. In trade mode `-card <id,id>` puts those on top of our
/// side, `trade` also scans the first last, and `trade-list` is then our list.
/// `-invented YES` has only cards that don't exist in the portfolio, in the set moss1: moss1-012 has one copy, moss1-034 five and moss1-051 forty.
/// Two of its graded copies have a price for their grade, moss1-095 and moss1-097; `-graded none` is as before there were any such prices.
/// `number-only` is the card that `scan` shows, recognised by its number alone. `wrong-card` is the search after "Wrong card" for the card that `scan` shows.
/// `search` is the search by hand open on the scan screen, `search-chosen` the same with a series and a set chosen, `picked` the panel with
/// the card of `-card` chosen by hand (`-add YES` also adds it), and `trade-picked` the same card in trade mode. `search-bench` measures the search with 60,000 invented cards and shows the times.
/// `choose-language` offers cards in three languages, `-card <id>` also opens one of them large.
/// `-results ask|on|off|closed` is what the sample user has said about sending scan results: `ask` nothing yet, so that `portfolio` asks, `on` yes with 128
/// sent, `off` no with 128 sent, and `closed` yes while the server takes none. Without it the server is an older one, and nothing of it shows.
/// `-section scans` scrolls the settings to the saved scans.
/// `-seen <id,id,...>`, without `-preview` and `-screen`, scans these cards as the recogniser would, for a simulator where it can't. They are saved like
/// real scans. `gave-up` is a card that is never decided, `ask:<id>+<id>` a question between two cards, and `picture:<id>` one that isn't there, but
/// has the picture of this card in another language.
/// Screens: fetching, fetching-no-answer, other-language, other-language-coming, other-language-no-answer, unknown-set-coming, unknown-set-no-answer,
/// known-picture, known-picture-preview, known-picture-english, known-picture-unread, trade-known-picture, trade-unknown-set-no-answer, scan, trade, trade-list, trade-card, trade-choose, trade-removed, trade-done,
/// trade-attention, trade-finished, trade-undo, trade-changed, found-preview, number-only, wrong-card, search, search-chosen, picked, trade-picked, search-bench, choose, choose-preview, choose-language, choose-many, looking, unknown-set, recent, denied, portfolio, set, set-card,
/// set-unknown, card, condition-help, grading, grading-edit, grading-help, grading-code, portfolio-empty, database-error, address, providers, no-user, settings, currency, sign-in-again, first-sync,
/// no-answer.
enum DebugLaunch {
    static let preview = ProcessInfo.processInfo.arguments.contains("-preview")
    static let screen = value("screen")
    static let card = value("card")
    static let set = value("set")
    static let frames = value("frames")
    static let pictures = value("pictures")
    static let history = value("history").flatMap { Int($0) } ?? 500
    static let add = value("add") != nil
    static let graded = value("graded")
    static let invented = value("invented") != nil
    static let avatar = value("avatar") != nil
    static let share = value("share").flatMap(Double.init)
    static let rates = value("rates")
    static let grade = value("grade")
    static let code = value("code")
    static let shopCode = value("shopcode")
    static let camera = value("camera")
    static let results = value("results")
    static let section = value("section")
    static let seen = value("seen")
    static let trade = value("trade").flatMap { Int($0) } ?? 4
    static let copy = value("copy").flatMap { Int($0) }
    static let noLogos = flag("no-logos")

    /// An argument without a value, read as `-preview` is: from the arguments themselves, not as a setting. Read as a
    /// setting it is nil in `scripts/smoke.sh`, where the next argument is `-AppleLanguages`, another setting's name.
    private static func flag(_ name: String) -> Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-\(name)")
        #else
        false
        #endif
    }

    private static func value(_ name: String) -> String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: name)
        #else
        nil
        #endif
    }
}
