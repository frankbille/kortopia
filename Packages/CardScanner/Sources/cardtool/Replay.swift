import CardScanner
import CoreImage
import Foundation

func loadIndex() throws -> CardIndex {
    let start = CardRecognizer.now()
    let index = try CardIndex(directory: cardData)
    print(String(format: "index: %d cards loaded in %.0f ms", index.cards.count, CardRecognizer.now() - start))
    return index
}

func median(_ a: [Double]) -> String { a.isEmpty ? "-" : String(format: "%.1f", a.sorted()[a.count / 2]) }

/// Replays camera frames saved by the app (a folder with log.jsonl and frames/). Scans not marked wrong count as truth.
func photos(_ dir: URL, verbose: Bool) throws {
    let index = try loadIndex(), recognizer = CardRecognizer(index: index)
    let log = try String(contentsOf: dir.appendingPathComponent("log.jsonl"), encoding: .utf8).split(separator: "\n")
        .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    let bad = Set(log.filter { $0["event"] as? String == "wrong" }.compactMap { $0["frame"] as? String })
    var n = 0, top1 = 0, accepted: [String: Int] = [:], wrong = 0, open = 0
    for e in log where e["event"] as? String == "scan" {
        guard let id = e["frame"] as? String, var truth = e["card"] as? String, !bad.contains(id),
              let image = CIImage(contentsOf: dir.appendingPathComponent("frames/\(id).jpg")) else { continue }
        if !truth.contains("/") { truth = "en/" + truth }  // the prototype saved ids without the language
        n += 1
        let r = try recognizer.recognize(frame: image)
        if r.candidates[0].card.id == truth { top1 += 1 }
        var tracker = ScanTracker(), outcome = "undecided"
        decide: for _ in 0..<15 {
            switch tracker.feed(r, numberOnly: index.numberOnly, now: 0) {
            case .none, .abandoned: continue
            case .accept(let c, let how): outcome = c.id == truth ? how.rawValue : "WRONG \(c.id) (\(how))"
            case .choose(let c): outcome = c.contains { $0.id == truth } ? "asked" : "WRONG choices \(c.map(\.id))"
            }
            break decide
        }
        if outcome.hasPrefix("WRONG") { wrong += 1 } else if outcome == "undecided" { open += 1 } else { accepted[outcome, default: 0] += 1 }
        if verbose || outcome.hasPrefix("WRONG") || outcome == "undecided" || r.candidates[0].card.id != truth {
            print("  \(id) \(truth): \(outcome); art says \(r.candidates.prefix(3).map { "\($0.card.id) \($0.similarity)" }) read \(r.printed)")
        }
    }
    print("real photos \(n): art top-1 \(top1), decided right \(accepted.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }), wrong \(wrong), undecided \(open)")
}

/// The series a set belongs to, for the summary of `scan`.
func series(_ set: String) -> String {
    if set.first?.isNumber == true { return set.hasPrefix("30th") ? "me" : "mc" }
    let special = ["det1": "sm", "cel25": "swsh", "cel25cc": "swsh", "fut2020": "swsh", "g1": "xy", "dc1": "xy", "dv1": "bw",
                   "ru1": "pl", "np": "pop", "bog": "ecard", "si1": "neo", "mfb": "mc", "miscp": "misc", "col1": "col"]
    if let s = special[set] { return s }
    return ["swsh", "sv", "sm", "me", "xy", "bw", "hgss", "pl", "dp", "tk", "pop", "ecard", "ex", "lc", "neo", "gym", "base"]
        .first { set.hasPrefix($0) } ?? "misc"
}

struct Tally {
    var scans = 0, right = 0, wrong = 0, asked = 0, askedWrong = 0, undecided = 0
}

/// Whole simulated scans, frame by frame, through the app's decision logic. A prefix picks cards, e.g. "svp".
func scan(_ n: Int, prefix: String, noArt: Bool, each: Bool, unknown: Bool) throws {
    let index = try loadIndex(), recognizer = CardRecognizer(index: index), ci = CIContext()
    var g = RNG(s: 42)
    // A card that is compared with the picture of another can't be scanned from it when the number on it is the other's.
    let printed = Dictionary(uniqueKeysWithValues: index.cards.map { ($0.id, $0.printed) })
    var picked = index.cards.filter { !$0.refs.isEmpty }.shuffled(using: &g)
        .filter { card in card.refs.first.map { (printed["\(card.language)/\($0)"] ?? card.printed) == card.printed } ?? false }
        .filter { $0.id.hasPrefix(prefix) || $0.id.dropFirst($0.language.count + 1).hasPrefix(prefix) }
    if each {
        picked = Dictionary(grouping: picked) { series($0.setID) }.sorted { $0.key < $1.key }.flatMap { $0.value.prefix(n) }
    } else {
        picked = Array(picked.prefix(n))
    }
    var tallies: [String: Tally] = [:], how: [String: Int] = [:], frames: [Int] = []
    var edges: [Double] = [], art: [Double] = [], number: [Double] = [], total: [Double] = [], newer: [Double] = []
    scans: for (i, card) in picked.enumerated() {
        var tracker = ScanTracker(), tally = Tally(scans: 1)
        defer {
            let s = series(card.setID), t = tallies[s] ?? Tally()
            tallies[s] = Tally(scans: t.scans + 1, right: t.right + tally.right, wrong: t.wrong + tally.wrong, asked: t.asked + tally.asked,
                               askedWrong: t.askedWrong + tally.askedWrong, undecided: t.undecided + tally.undecided)
        }
        // A card that isn't in the data, and neither is any card with the same artwork.
        let left: Set<String> = unknown ? Set([card.id] + index.sharingArtwork(card).map(\.id)) : []
        let numberOnlyCards = index.numberOnly.filter { !left.contains($0.value.id) }
        for f in 0..<20 {
            let s = try syntheticFrame(card.refs[0], seed: UInt64(5000 + i), shake: UInt64(f))
            var r = try recognizer.recognize(frame: CIImage(cgImage: ci.createCGImage(s, from: s.extent)!), without: left)
            var numberOnly = numberOnlyCards
            edges.append(r.edgesMs); art.append(r.artMs); number.append(r.numberMs); total.append(r.totalMs)
            if series(card.setID) == "sv" { newer.append(r.totalMs) }
            if noArt, let printed = card.printed {  // pretend there was no image of this card
                r.candidates.removeAll { $0.card.id == card.id }
                r.confirmed = r.confirmed?.id == card.id ? nil : r.confirmed
                numberOnly[printed] = card
            }
            switch tracker.feed(r, numberOnly: numberOnly, now: 0) {
            case .none, .abandoned: continue
            case .accept(let c, let match):
                frames.append(f + 1)
                if c.id == card.id && !unknown {
                    tally.right = 1
                    how[match.rawValue, default: 0] += 1
                } else {
                    tally.wrong = 1
                    print("  WRONG \(card.id) \(card.name) -> \(c.id) \(c.name) (\(match)) sim \(r.candidates[0].similarity) margin \(r.margin) read \(r.printed)")
                }
            case .choose(let c):
                if unknown || c.contains(where: { $0.id == card.id }) {
                    tally.asked = 1
                } else {
                    tally.askedWrong = 1
                    print("  OFFERED WITHOUT RIGHT CARD \(card.id) \(card.name) -> \(c.map(\.id))")
                }
            }
            continue scans
        }
        tally.undecided = 1
        if !unknown { print("  undecided \(card.id) \(card.name)") }
    }
    func line(_ t: Tally) -> String {
        unknown ? "scans \(t.scans): wrong accepts \(t.wrong), asked \(t.asked), undecided \(t.undecided)"
            : "scans \(t.scans): right \(t.right), wrong \(t.wrong), asked which \(t.asked), asked without the right card \(t.askedWrong), undecided \(t.undecided)"
    }
    var sum = Tally()
    for (name, t) in tallies.sorted(by: { $0.key < $1.key }) {
        print("  \(name.padding(toLength: 6, withPad: " ", startingAt: 0)) \(line(t))")
        sum = Tally(scans: sum.scans + t.scans, right: sum.right + t.right, wrong: sum.wrong + t.wrong, asked: sum.asked + t.asked,
                    askedWrong: sum.askedWrong + t.askedWrong, undecided: sum.undecided + t.undecided)
    }
    print("all    \(line(sum)); \(how); median frames \(frames.isEmpty ? 0 : frames.sorted()[frames.count / 2])")
    print("median ms: edges \(median(edges)), artwork and search \(median(art)), number \(median(number)), total \(median(total)), total of sv \(median(newer))")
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
