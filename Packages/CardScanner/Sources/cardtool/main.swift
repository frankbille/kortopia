// cardtool index [--allow-removal] [--force]   write CardData from the catalog and images in the shared folder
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

let arguments = Array(CommandLine.arguments.dropFirst())
let flags = Set(arguments.filter { $0.hasPrefix("-") }), values = arguments.filter { !$0.hasPrefix("-") }

do {
    switch values.first {
    case "index": try index(allowRemoval: flags.contains("--allow-removal"), force: flags.contains("--force"))
    case "photos": try photos(values.count > 1 ? URL(fileURLWithPath: values[1]) : shared.appendingPathComponent("scan-photos"), verbose: flags.contains("-v"))
    case "scan":
        try scan(values.count > 1 ? Int(values[1]) ?? 100 : 100, prefix: values.count > 2 ? values[2] : "",
                 noArt: flags.contains("--no-art"), each: flags.contains("--each"), unknown: flags.contains("--unknown"))
    case "bench": try bench()
    default: fail("usage: cardtool index [--allow-removal] [--force] | photos [dir] [-v] | scan [n] [prefix] [--no-art] [--each] [--unknown] | bench")
    }
} catch {
    fail("\(error)")
}
