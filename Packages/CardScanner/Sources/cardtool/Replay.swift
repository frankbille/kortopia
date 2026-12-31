import CardScanner
import CoreImage
import Foundation
import Synchronization

func loadIndex() throws -> CardIndex {
    let start = CardRecognizer.now()
    let index = try CardIndex(directory: cardData, languages: ProcessInfo.processInfo.environment["KORTOPIA_LANGUAGES"]?.split(separator: ",").map(String.init) ?? [])
    print(String(format: "index: %d cards loaded in %.0f ms", index.cards.count, CardRecognizer.now() - start))
    return index
}

func median(_ a: [Double]) -> String { a.isEmpty ? "-" : String(format: "%.1f", a.sorted()[a.count / 2]) }

/// The saved scans that somebody knows the card of: what was decided now, and how.
struct Tally {
    var n = 0, top1 = 0, accepted: [String: Int] = [:], wrong = 0, open = 0

    mutating func add(_ outcome: String, artFirst: Bool) {
        n += 1
        if artFirst { top1 += 1 }
        if outcome.hasPrefix("WRONG") { wrong += 1 } else if outcome == "undecided" { open += 1 } else { accepted[outcome, default: 0] += 1 }
    }

    func line(_ name: String) -> String {
        "\(name) \(n): art top-1 \(top1), decided right \(accepted.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }), wrong \(wrong), undecided \(open)"
    }
}

/// The saved scans that nobody knows the card of. They can only be compared with what the scanner answered then.
struct Compared {
    var n = 0, same = 0, another = 0, asked = 0, undecided = 0

    mutating func add(_ now: ScanTracker.Event, then: SavedScan.Answer) {
        n += 1
        switch (now, then) {
        case (.accept(let c, _), .card(let id)) where c.id == id: same += 1
        case (.choose(let c), .asked(let ids)) where c.contains { ids.contains($0.id) }: same += 1
        case (.none, .gaveUp): same += 1
        case (.accept, _), (.choose, .asked): another += 1
        case (.choose, _): asked += 1
        default: undecided += 1
        }
    }

    func line(_ name: String, same words: String) -> String {
        "\(name) \(n): \(words) \(same), another answer \(another), asked \(asked), undecided \(undecided) (doesn't count)"
    }
}

/// The group that a scan counts in, and the card it is of. nil when that isn't known.
/// - Parameter checked: the answers in the log were checked by hand, so a card that nobody said anything about counts too.
func counted(_ scan: SavedScan, checked: Bool) -> (group: String, card: String)? {
    switch (scan.truth, scan.answer) {
    case (.confirmed(let card), _): ("confirmed", card)
    case (.corrected(let card), _): ("corrected", card)
    case (.unknown, .card(let card)) where checked: ("checked by hand", card)
    default: nil
    }
}

/// Replays camera frames saved by the app (a folder with log.jsonl and frames/).
func photos(_ dir: URL, checked: Bool, verbose: Bool) throws {
    let index = try loadIndex(), recognizer = CardRecognizer(index: index)
    var groups: [String: Tally] = [:], all = Tally(), unknown = Compared(), wrong = Compared()
    for scan in SavedScan.read(try Data(contentsOf: dir.appendingPathComponent("log.jsonl"))) {
        guard let image = CIImage(contentsOf: dir.appendingPathComponent("frames/\(scan.frame).jpg")) else { continue }
        let r = try recognizer.recognize(frame: image)
        var tracker = ScanTracker(), now = ScanTracker.Event.none
        decide: for _ in 0..<15 {
            switch tracker.feed(r, numberOnly: index.numberOnly, now: 0) {
            case .none, .abandoned: continue
            case let event: now = event
            }
            break decide
        }
        var seen: String { "art says \(r.candidates.prefix(3).map { "\($0.card.id) \($0.similarity)" }) read \(r.printed)" }

        if let (group, truth) = counted(scan, checked: checked) {
            let outcome = switch now {
            case .accept(let c, let how): c.id == truth ? how.rawValue : "WRONG \(c.id) (\(how))"
            case .choose(let c): c.contains { $0.id == truth } ? "asked" : "WRONG choices \(c.map(\.id))"
            case .none, .abandoned: "undecided"
            }
            let artFirst = r.candidates.first?.card.id == truth
            groups[group, default: Tally()].add(outcome, artFirst: artFirst)
            all.add(outcome, artFirst: artFirst)
            if verbose || outcome.hasPrefix("WRONG") || outcome == "undecided" || !artFirst {
                print("  \(scan.frame) \(truth): \(outcome); \(seen)")
            }
        } else {
            if scan.truth == .wrong { wrong.add(now, then: scan.answer) } else { unknown.add(now, then: scan.answer) }
            if verbose {
                let answer = switch now {
                case .accept(let c, let how): "\(c.id) (\(how))"
                case .choose(let c): "asked \(c.map(\.id))"
                case .none, .abandoned: "undecided"
                }
                print("  \(scan.truth == .wrong ? "was wrong" : "unknown") \(scan.frame) then \(scan.answer): now \(answer); \(seen)")
            }
        }
    }
    for name in ["confirmed", "corrected", "checked by hand"] {
        if let tally = groups[name] { print(tally.line(name)) }
    }
    print(all.line("real photos"))
    if unknown.n > 0 { print(unknown.line("unknown", same: "as then")) }
    if wrong.n > 0 { print(wrong.line("wrong, right card not known", same: "the same wrong answer")) }
}

/// The series a card belongs to, for the summary of `scan`: in other languages than English the letters its set begins with.
func series(_ card: Card) -> String {
    let set = card.setID
    guard card.language == "en" else { return "\(card.language)/\(set.prefix { $0.isUppercase })" }
    if set.first?.isNumber == true { return set.hasPrefix("30th") ? "me" : "mc" }
    let special = ["det1": "sm", "cel25": "swsh", "cel25cc": "swsh", "fut2020": "swsh", "g1": "xy", "dc1": "xy", "dv1": "bw",
                   "ru1": "pl", "np": "pop", "bog": "ecard", "si1": "neo", "mfb": "mc", "miscp": "misc", "col1": "col"]
    if let s = special[set] { return s }
    return ["swsh", "sv", "sm", "me", "xy", "bw", "hgss", "pl", "dp", "tk", "pop", "ecard", "ex", "lc", "neo", "gym", "base"]
        .first { set.hasPrefix($0) } ?? "misc"
}

enum Outcome: String { case right, wrong, asked, askedWithout = "asked without", undecided }

/// One simulated scan.
struct Scanned {
    let card: Card
    var outcome = Outcome.undecided, note = "", frames = 20
    var rank = -1, behind: Float = 0, sim: Float = 0
    var ms: [(edges: Double, art: Double, number: Double, script: Double)] = []
}

/// Whole simulated scans, frame by frame, through the app's decision logic. A prefix picks cards, e.g. "svp" or "ja/SV2a".
func scan(_ n: Int, prefix: String, flags: Set<String>, languages: [String], out: String?) throws {
    let each = flags.contains("--each"), unknown = flags.contains("--unknown"), alone = flags.contains("--alone")
    let index = try loadIndex()
    var g = RNG(s: 42)
    let sets = try CardIndex.sets(in: cardData)
    let refs = Dictionary(uniqueKeysWithValues: sets.flatMap { set in set.cards.map { ("\(set.language)/\($0.id)", $0.refs) } })
    // A card that is compared with the picture of another can't be scanned from it when the number on it is the other's.
    var picked: [Card] = []
    let printed = Dictionary(uniqueKeysWithValues: index.cards.map { ($0.id, $0.printed) })
    for language in index.languages where languages.isEmpty || languages.contains(language) {
        let some = index.cards.filter { $0.language == language && $0.pictured }.shuffled(using: &g)
            .filter { card in refs[card.id]!.first.map { (printed["\(card.language)/\($0)"] ?? card.printed) == card.printed } ?? false }
            .filter { $0.id.hasPrefix(prefix) || $0.id.dropFirst($0.language.count + 1).hasPrefix(prefix) }
        picked += each ? Dictionary(grouping: some) { series($0) }.sorted { $0.key < $1.key }.flatMap { $0.value.prefix(n) } : Array(some.prefix(n))
    }

    let cards = picked
    @Sendable func one(_ i: Int, _ recognizer: CardRecognizer, _ ci: CIContext) throws -> Scanned {
        let card = cards[i]
        var tracker = ScanTracker(), scanned = Scanned(card: card)
        // A card that isn't in the data, and neither is any card in its language with the same artwork.
        let left: Set<String> = unknown ? Set([card.id] + index.sharingArtwork(card).filter { $0.language == card.language }.map(\.id)) : []
        let numberOnly = index.numberOnly.filter { !left.contains($0.value.id) }
        for f in 0..<20 {
            let s = try syntheticFrame(refs[card.id]![0], seed: UInt64(5000 + i), shake: UInt64(f))
            let r = try recognizer.recognize(frame: CIImage(cgImage: ci.createCGImage(s, from: s.extent)!), script: tracker.script, without: left)
            scanned.ms.append((r.edgesMs, r.artMs, r.numberMs, r.scriptMs))
            func seen() -> String {
                "sim \(r.candidates.first?.similarity ?? 0) margin \(r.margin) read \(r.printed) script \(r.script?.rawValue ?? "-")"
            }
            switch tracker.feed(r, numberOnly: numberOnly, now: 0) {
            case .none, .abandoned:
                scanned.note = seen()
                continue
            case .accept(let c, let match):
                scanned.outcome = c.id == card.id && !unknown ? .right : .wrong
                scanned.note = scanned.outcome == .right ? match.rawValue : "-> \(c.id) \(c.name) (\(match)) \(seen())"
                if let i = r.candidates.firstIndex(where: { $0.card == c }) { scanned.rank = i; scanned.behind = r.candidates[0].similarity - r.candidates[i].similarity; scanned.sim = r.candidates[i].similarity }
            case .choose(let c):
                scanned.outcome = unknown || c.contains { $0.id == card.id } ? .asked : .askedWithout
                scanned.note = "\(c.map(\.id)) \(seen())"
            }
            scanned.frames = f + 1
            break
        }
        return scanned
    }

    // Side by side, as that is quicker. `--alone` is one at a time, for the time that a frame takes.
    let workers = alone ? 1 : 4
    let done = Mutex<[Int: Result<Scanned, Error>]>([:])
    DispatchQueue.concurrentPerform(iterations: workers) { w in
        let recognizer = CardRecognizer(index: index), ci = CIContext()
        for i in stride(from: w, to: cards.count, by: workers) {
            let result = autoreleasepool { Result { try one(i, recognizer, ci) } }
            done.withLock { $0[i] = result }
        }
    }
    let all = try done.withLock { done in try picked.indices.map { try done[$0]!.get() } }
    for s in all where s.outcome != .right && s.outcome != .asked && !(unknown && s.outcome == .undecided) {
        print("  \(s.outcome.rawValue.uppercased()) \(s.card.id) \(s.card.name) \(s.note)")
    }
    func line(_ some: [Scanned]) -> String {
        func count(_ o: Outcome) -> Int { some.count { $0.outcome == o } }
        return unknown ? "scans \(some.count): wrong accepts \(count(.wrong)), asked \(count(.asked)), undecided \(count(.undecided))"
            : "scans \(some.count): right \(count(.right)), wrong \(count(.wrong)), asked which \(count(.asked)), asked without the right card \(count(.askedWithout)), undecided \(count(.undecided))"
    }
    if each || index.languages.count > 1 {
        for (name, some) in Dictionary(grouping: all, by: { each ? series($0.card) : $0.card.language }).sorted(by: { $0.key < $1.key }) {
            print("  \(name.padding(toLength: 14, withPad: " ", startingAt: 0)) \(line(some))")
        }
    }
    let right = all.filter { $0.outcome == .right }, ms = all.flatMap(\.ms)
    print("all    \(line(all)); \(Dictionary(grouping: right, by: \.note).mapValues(\.count)); median frames \(right.map(\.frames).sorted().dropFirst(right.count / 2).first ?? 0)")
    print("median ms: edges \(median(ms.map(\.edges))), artwork and search \(median(ms.map(\.art))), number \(median(ms.map(\.number))), "
          + "language \(median(ms.map(\.script).filter { $0 > 0 })) in \(ms.count { $0.script > 0 }) of \(ms.count) frames, total \(median(ms.map { $0.edges + $0.art + $0.number + $0.script }))"
          + (alone ? "" : " (several at a time)"))
    if let out {
        try all.map { "\($0.card.id)\t\($0.outcome.rawValue)\t\($0.frames)\t\($0.rank)\t\($0.behind)\t\($0.sim)\t\($0.note)" }.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }
}

/// Index load and search time.
func bench() throws {
    var loads: [Double] = [], searches: [Double] = []
    var index: CardIndex!
    for _ in 0..<7 {
        let start = CardRecognizer.now()
        index = try CardIndex(directory: cardData)
        loads.append(CardRecognizer.now() - start)
    }
    let values = index.values
    for i in 0..<100 {
        let row = i * index.dim * 2 * 37 % values.count
        let art = Array(values[row..<row + index.dim]), full = Array(values[row + index.dim..<row + index.dim * 2])
        let start = CardRecognizer.now()
        _ = index.search(art: art, full: full)
        searches.append(CardRecognizer.now() - start)
    }
    print("\(index.cards.count) cards, \(values.count / index.dim / 2) images")
    print("load ms: first \(String(format: "%.1f", loads[0])), median \(median(loads)); search ms: median \(median(searches))")
}
