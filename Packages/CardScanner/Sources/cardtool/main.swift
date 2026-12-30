// cardtool index [--allow-removal] [--force]   write CardData from .build/catalog and the images in the shared folder
// cardtool photos [dir] [-v]                   replay saved camera frames through the recogniser
// cardtool scan [n] [prefix] [--no-art]        simulated scans, frame by frame, of random cards
//               [--each]                       n cards of each series
//               [--unknown]                    of cards that are left out of the data, so that any accept is wrong
// cardtool bench                              index load and search time
import Foundation

let shared = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORTOPIA_SHARED"]
    ?? NSHomeDirectory() + "/Library/Application Support/Kortopia")

/// The repo's CardData, found from the current directory or set with KORTOPIA_CARDDATA.
let cardData: URL = {
    if let path = ProcessInfo.processInfo.environment["KORTOPIA_CARDDATA"] { return URL(fileURLWithPath: path) }
    var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    while dir.path != "/" {
        let candidate = dir.appendingPathComponent("CardData")
        if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        dir.deleteLastPathComponent()
    }
    fail("no CardData folder here or above")
}()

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

do {
    if values.first != nil { waitForTurn() }
    switch values.first {
    case "index": try index(allowRemoval: flags.contains("--allow-removal"), force: flags.contains("--force"))
    case "photos": try photos(values.count > 1 ? URL(fileURLWithPath: values[1]) : shared.appendingPathComponent("scan-photos"), verbose: flags.contains("-v"))
    case "scan":
        try scan(values.count > 1 ? Int(values[1]) ?? 100 : 100, prefix: values.count > 2 ? values[2] : "", flags: flags,
                 languages: options["--language"].map { $0.split(separator: ",").map(String.init) } ?? [], out: options["--out"])
    case "numbers": try numberTrial(Int(values[1])!)
    case "trial": try trial(Int(values[1])!, verbose: flags.contains("-v"))
    case "bench": try bench()
    default: fail("usage: cardtool index [--allow-removal] [--force] | photos [dir] [-v] | scan [n] [prefix] [--no-art] [--each] [--unknown] | bench")
    }
} catch {
    fail("\(error)")
}
