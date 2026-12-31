// cardtool index [--allow-removal] [--force]   fingerprints of .build/catalog beside the card data folder, written into it
// cardtool photos [dir] [-v] [--checked]       replay saved camera frames through the recogniser: only scans that were confirmed or corrected count
//               [--checked]                    the answers were checked by hand, so those that nobody marked count too, as in the shared scan-photos
// cardtool scan [n] [prefix]                   simulated scans, frame by frame, of n random cards of each language
//               [--each]                       n cards of each series
//               [--unknown]                    of cards that are left out of the data, so that any accept is wrong
//               [--alone]                      one scan at a time, to time a frame
//               [--language=en,ja]             cards of these languages only
//               [--out=file]                   a line for each scan
// cardtool bench                               index load and search time
//
// The card data folder is KORTOPIA_CARDDATA, or scanner/cards in the shared folder (KORTOPIA_SHARED), which scripts/scanner_data.py makes.
// KORTOPIA_LANGUAGES=en,ja loads only some languages for photos and scan.
import Foundation

let shared = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORTOPIA_SHARED"]
    ?? NSHomeDirectory() + "/Library/Application Support/Kortopia")

let cardData = ProcessInfo.processInfo.environment["KORTOPIA_CARDDATA"].map { URL(fileURLWithPath: $0) }
    ?? shared.appendingPathComponent("scanner/cards")

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// Waits until no other worktree uses the shared folder: Vision fails or hangs when several programs use it at once.
/// The lock goes when the process ends.
func waitForTurn() {
    let lock = open(shared.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) != 0 else { return }
    print("waiting for another worktree to finish with the cards")
    fflush(stdout)
    flock(lock, LOCK_EX)
}

let arguments = Array(CommandLine.arguments.dropFirst())
/// "--language=ja": the ones with a value.
let options = Dictionary(arguments.filter { $0.hasPrefix("--") && $0.contains("=") }.map { ($0.prefix { $0 != "=" }.description, String($0.drop { $0 != "=" }.dropFirst())) }) { $1 }
let flags = Set(arguments.filter { $0.hasPrefix("-") }), values = arguments.filter { !$0.hasPrefix("-") }

if ["photos", "scan", "bench"].contains(values.first), !FileManager.default.fileExists(atPath: cardData.path) {
    fail("There are no cards in \(cardData.path): run scripts/scanner_data.py first.")
}

do {
    if values.first != nil { waitForTurn() }
    switch values.first {
    case "index": try index(allowRemoval: flags.contains("--allow-removal"), force: flags.contains("--force"))
    case "photos":
        // The shared folder's photos are from a prototype that never said "confirmed", but its answers were checked by hand.
        let own = shared.appendingPathComponent("scan-photos"), dir = values.count > 1 ? URL(fileURLWithPath: values[1]) : own
        try photos(dir, checked: flags.contains("--checked") || dir.resolvingSymlinksInPath().path == own.resolvingSymlinksInPath().path,
                   verbose: flags.contains("-v"))
    case "scan":
        try scan(values.count > 1 ? Int(values[1]) ?? 100 : 100, prefix: values.count > 2 ? values[2] : "", flags: flags,
                 languages: options["--language"].map { $0.split(separator: ",").map(String.init) } ?? [], out: options["--out"])
    case "bench": try bench()
    default: fail("usage: cardtool index [--allow-removal] [--force] | photos [dir] [-v] [--checked] | scan [n] [prefix] [--each] [--unknown] [--alone] [--language=en,ja] [--out=file] | bench")
    }
} catch {
    fail("\(error)")
}
