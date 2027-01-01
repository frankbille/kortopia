import CardScanner
import Foundation
import KortopiaKit
import SwiftUI

#if DEBUG
/// Measures the search with 60,000 invented cards on the device itself: `-screen search-bench`. The numbers are shown and
/// written to `search-bench.txt` in the app's temporary folder, read from the Mac with `simctl get_app_container`.
struct SearchBenchView: View {
    @State private var text = "Measuring…"

    var body: some View {
        ScrollView {
            Text(verbatim: text).font(.system(.body, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .task { await measure() }
    }

    private func measure() async {
        let cards = Self.invented(60_000)
        let clock = ContinuousClock()
        var finder: CardFinder!
        let build = clock.measure { finder = CardFinder(cards) }
        var times: [Duration] = []
        for word in ["pebblit", "12", "set 3 12", "ba", "s10", "012/150", "ko pa", "set 39"] {
            for _ in 0..<3 { times.append(clock.measure { _ = finder.find(word, first: "en") }) }
        }
        times.sort()
        let report = """
            60,000 cards, with series and other names
            finder built in \(build)
            24 searches: median \(times[times.count / 2]), slowest \(times.last!)
            """
        text = report
        try? report.write(to: URL.temporaryDirectory.appending(path: "search-bench.txt"), atomically: true, encoding: .utf8)
    }

    /// As many invented cards as the server has, in four languages, with a series and other names like the real ones have.
    private static func invented(_ count: Int) -> [CatalogCard] {
        let syllables = "ba be bi bo da de du fa fe go ka ki ko la le li lo ma me mi mo na ne no pa pe pi ra re ri ro sa se so ta te ti to va ve".split(separator: " ")
        var dice = Dice(state: 7)
        func name() -> String { (0..<3).map { _ in syllables.randomElement(using: &dice)! }.joined().capitalized }
        let sizes = ["en": 30_000, "ja": 15_000, "zh-tw": 8_000, "zh-cn": 7_000]
        var cards: [CatalogCard] = []
        for (language, total) in sizes {
            for index in 0..<total {
                let set = index / 150, number = index % 150 + 1
                let id = "\(language)/s\(set)-\(String(format: "%03d", number))"
                let card = SavedCard(id: id, name: name(), number: "\(String(format: "%03d", number))/150", setID: "s\(set)",
                                     setName: "Set \(set)", versions: ["normal", "reverse"])
                cards.append(CatalogCard(card: card, series: "Series \(set / 10)", names: ["Other \(number)"], setNames: ["Setname \(set)"]))
            }
        }
        return cards
    }
}

private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
#endif
