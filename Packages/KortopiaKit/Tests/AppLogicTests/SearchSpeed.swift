import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

/// How long the search among all cards takes with 60,000 invented cards, before and after the series and other names.
/// Not part of the tests:
///
///     KORTOPIA_MEASURE=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KortopiaKit --filter SearchSpeed
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KORTOPIA_MEASURE"] != nil))
struct SearchSpeed {
    @Test func measure() {
        let syllables = "ba be bi bo da de du fa fe go ka ki ko la le li lo ma me mi mo na ne no pa pe pi ra re ri ro sa se so ta te ti to va ve".split(separator: " ")
        var dice = Dice(state: 7)
        func name() -> String { (0..<3).map { _ in syllables.randomElement(using: &dice)! }.joined().capitalized }
        let sizes = ["en": 30_000, "ja": 15_000, "zh-tw": 8_000, "zh-cn": 7_000]
        var plain: [SavedCard] = [], rich: [CatalogCard] = []
        for (language, count) in sizes {
            for index in 0..<count {
                let set = index / 150, number = index % 150 + 1
                let card = SavedCard(id: "\(language)/s\(set)-\(String(format: "%03d", number))", name: name(),
                                     number: "\(String(format: "%03d", number))/150", setID: "s\(set)", setName: "Set \(set)",
                                     versions: ["normal", "reverse"])
                plain.append(card)
                rich.append(CatalogCard(card: card, series: "Series \(set / 10)", names: ["Other \(number)"], setNames: ["Setname \(set)"]))
            }
        }
        #expect(plain.count == 60_000)
        let clock = ContinuousClock()
        let texts = ["pebblit", "12", "set 3 12", "ba", "s10", "012/150", "ko pa", "set 39"]
        func measure(_ make: () -> CardFinder) -> (build: Duration, median: Duration, slowest: Duration) {
            var finder: CardFinder!
            let build = clock.measure { finder = make() }
            var times: [Duration] = []
            for text in texts {
                for _ in 0..<3 { times.append(clock.measure { _ = finder.find(text, first: "en") }) }
            }
            times.sort()
            return (build, times[times.count / 2], times.last!)
        }
        let before = measure { CardFinder(plain) }
        let after = measure { CardFinder(rich) }
        print("""
            60,000 cards, this Mac, release:
            without series and names (as before): finder built in \(before.build), searches median \(before.median), slowest \(before.slowest)
            with series and names (now): finder built in \(after.build), searches median \(after.median), slowest \(after.slowest)
            """)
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
