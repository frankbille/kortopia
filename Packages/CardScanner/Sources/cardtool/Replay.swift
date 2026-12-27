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

/// Whole simulated scans, frame by frame, through the app's decision logic. A prefix picks cards, e.g. "svp".
func scan(_ n: Int, prefix: String, noArt: Bool) throws {
    let index = try loadIndex(), recognizer = CardRecognizer(index: index), ci = CIContext()
    var g = RNG(s: 42)
    let picked = index.cards.filter { !$0.refs.isEmpty }.shuffled(using: &g)
        .filter { $0.id.hasPrefix(prefix) || $0.id.dropFirst($0.language.count + 1).hasPrefix(prefix) }.prefix(n)
    var right: [String: Int] = [:], wrong = 0, offered = 0, offeredWrong = 0, undecided = 0, frames: [Int] = []
    var edges: [Double] = [], art: [Double] = [], number: [Double] = [], total: [Double] = []
    scans: for (i, card) in picked.enumerated() {
        var tracker = ScanTracker()
        for f in 0..<20 {
            let s = try syntheticFrame(card.refs[0], seed: UInt64(5000 + i), shake: UInt64(f))
            var r = try recognizer.recognize(frame: CIImage(cgImage: ci.createCGImage(s, from: s.extent)!)), numberOnly = index.numberOnly
            edges.append(r.edgesMs); art.append(r.artMs); number.append(r.numberMs); total.append(r.totalMs)
            if noArt, let printed = card.printed {  // pretend there was no image of this card
                r.candidates.removeAll { $0.card.id == card.id }
                r.confirmed = r.confirmed?.id == card.id ? nil : r.confirmed
                numberOnly[printed] = card
            }
            switch tracker.feed(r, numberOnly: numberOnly, now: 0) {
            case .none, .abandoned: continue
            case .accept(let c, let how):
                frames.append(f + 1)
                if c.id == card.id { right[how.rawValue, default: 0] += 1 } else { wrong += 1; print("  WRONG \(card.id) \(card.name) -> \(c.id) \(c.name) (\(how)) sim \(r.candidates[0].similarity) margin \(r.margin)") }
            case .choose(let c):
                if c.contains(where: { $0.id == card.id }) { offered += 1 } else { offeredWrong += 1; print("  OFFERED WITHOUT RIGHT CARD \(card.id) \(card.name) -> \(c.map(\.id))") }
            }
            continue scans
        }
        undecided += 1
        print("  undecided \(card.id) \(card.name)")
    }
    print("scans \(picked.count): right \(right.values.reduce(0, +)) \(right), wrong \(wrong), asked which \(offered), asked without the right card \(offeredWrong), undecided \(undecided); median frames \(frames.isEmpty ? 0 : frames.sorted()[frames.count / 2])")
    print("median ms: edges \(median(edges)), artwork and search \(median(art)), number \(median(number)), total \(median(total))")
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
