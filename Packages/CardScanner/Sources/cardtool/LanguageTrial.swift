import CardScanner
import CoreImage
import Foundation
import Vision

struct Seen { var kana = 0, han = 0, latin = 0, hant = 0, hans = 0, text = "" }

func look(_ strings: [String]) -> Seen {
    var s = Seen(); s.text = strings.joined(separator: " | ")
    for u in s.text.unicodeScalars {
        switch u.value {
        case 0x3041...0x3096, 0x30A1...0x30FA: s.kana += 1
        case 0x4E00...0x9FFF: s.han += 1
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: s.latin += 1
        default: break
        }
    }
    return s
}

/// cardtool trial <n>: what the text reader says about pictures of each language, in simulated frames.
func trial(_ n: Int, verbose: Bool) throws {
    let sets = try CardIndex.sets(in: cardData), ci = CIContext(), recognizer = CardRecognizer()
    var g = RNG(s: 7)
    let regions: [(String, CGRect)] = [("name", CGRect(x: 0.03, y: 0.88, width: 0.94, height: 0.10)), ("body", CGRect(x: 0.04, y: 0.08, width: 0.92, height: 0.42)),
                                       ("low", CGRect(x: 0.04, y: 0.08, width: 0.92, height: 0.22))]
    let langs: [(String, [String])] = [("all", ["ja-JP", "zh-Hant", "zh-Hans", "en-US"]), ("en", ["en-US"]), ("ja", ["ja-JP"]), ("zh", ["zh-Hant", "zh-Hans"])]
    for language in ["en", "ja", "zh-tw", "zh-cn"] {
        let cards = sets.filter { $0.language == language }.flatMap { s in s.cards.filter { !$0.refs.isEmpty }.map { (s, $0) } }.shuffled(using: &g).prefix(n)
        var frames: [(String, CGImage)] = []
        for (i, (_, card)) in cards.enumerated() {
            let f = try syntheticFrame(card.refs[0], seed: UInt64(900 + i), shake: 1)
            let frame = CIImage(cgImage: ci.createCGImage(f, from: f.extent)!)
            frames.append((card.id + " " + card.name, recognizer.render(frame.cropped(to: CardGeometry.guide(in: frame.extent.size)))))
        }
        for (rn, region) in regions {
            for (ln, l) in langs {
                var kana = 0, han = 0, latin = 0, none = 0, ms: [Double] = [], lines: [String] = []
                for (id, image) in frames {
                    let r = VNRecognizeTextRequest()
                    r.recognitionLevel = .accurate; r.usesLanguageCorrection = false; r.recognitionLanguages = l; r.regionOfInterest = region
                    let t = CardRecognizer.now()
                    try VNImageRequestHandler(cgImage: image).perform([r])
                    ms.append(CardRecognizer.now() - t)
                    let s = look((r.results ?? []).compactMap { $0.topCandidates(1).first?.string })
                    let total = s.kana + s.han + s.latin
                    if total < 3 { none += 1 } else if s.kana * 5 > total { kana += 1 } else if (s.han + s.kana) * 3 > total { han += 1 } else { latin += 1 }
                    lines.append("      \(id): kana \(s.kana) han \(s.han) latin \(s.latin)" + (verbose ? " \(s.text.prefix(120))" : ""))
                }
                print("  \(language) \(rn) \(ln): latin \(latin) kana \(kana) han \(han) none \(none); median ms \(median(ms))")
                if verbose { print(lines.joined(separator: "\n")) }
            }
        }
    }
}

/// Where the number is, and whether it reads as expected, per set.
func numberTrial(_ n: Int) throws {
    let recognizer = CardRecognizer()
    var g = RNG(s: 7)
    for set in try CardIndex.sets(in: cardData) where set.language != "en" {
        var left = 0, right = 0, tried = 0, other: [String] = []
        for card in set.cards.filter({ !$0.refs.isEmpty }).shuffled(using: &g).prefix(n) {
            guard let want = set.card(card).printed ?? Int(card.number).map({ "\($0)/\(set.official)" }) else { continue }
            tried += 1
            let image = recognizer.render(try referenceImage(card.refs[0]))
            let (l, r) = try recognizer.numbers(image)
            if l.contains(want) { left += 1 } else if r.contains(want) { right += 1 } else { other += l + r }
        }
        print("  \(set.language)/\(set.id) \(set.releaseDate) \(set.official): of \(tried) left \(left) right \(right) else \(other.prefix(4))")
    }
}
