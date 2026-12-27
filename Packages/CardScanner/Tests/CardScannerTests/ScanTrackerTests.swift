import Testing
@testable import CardScanner

func card(_ id: String, printed: String? = nil, refs: [String]? = nil) -> Card {
    Card(id: "en/\(id)", name: id, number: id, setID: "s", setName: "Set", official: 198, refs: refs ?? [id], printed: printed)
}

/// A made-up frame: cards with their similarity, best first, and the numbers read.
private func frame(_ found: [(Card, Float)], read: [String] = []) -> FrameResult {
    var r = FrameResult(candidates: found.map { Candidate(card: $0.0, similarity: $0.1) }, printed: read)
    r.confirmed = CardRecognizer.confirm(r)
    return r
}

private let a = card("a", printed: "1/198"), b = card("b", printed: "2/198"), c = card("c", printed: "3/198")
private let promo = card("p", printed: "SVP 1", refs: [])
private let empty = frame([(c, 0.3)])

private struct Run {
    var tracker = ScanTracker()
    var numberOnly: [String: Card] = [:]

    /// Events other than `.none`, with the frame (from 1) they came on.
    mutating func feed(_ r: FrameResult, times: Int = 1) -> [(Int, ScanTracker.Event)] {
        (1...times).compactMap { i in
            let e = tracker.feed(r, numberOnly: numberOnly, now: Double(i))
            return e == .none ? nil : (i, e)
        }
    }

    mutating func events(_ r: FrameResult, times: Int = 1) -> [ScanTracker.Event] { feed(r, times: times).map(\.1) }
}

struct AcceptByNumber {
    @Test func oneFrameIsEnough() {
        var run = Run()
        #expect(run.events(frame([(a, 0.66), (b, 0.65)], read: ["1/198"])) == [.accept(a, how: .number)])
        #expect(run.events(frame([(a, 0.66), (b, 0.65)], read: ["1/198"]), times: 20) == [])
    }

    @Test func worksForACardThatIsNotFirst() {
        var run = Run()
        #expect(run.events(frame([(a, 0.80), (b, 0.61)], read: ["2/198"])) == [.accept(b, how: .number)])
    }

    @Test func aNumberThatLostItsFirstDigitConfirmsNothing() {
        let long = card("long", printed: "114/130"), short = card("short", printed: "14/130")
        #expect(frame([(long, 0.8), (short, 0.75)], read: ["14/130"]).confirmed == nil)
        #expect(frame([(long, 0.8), (short, 0.75)], read: ["14/130", "114/130"]).confirmed == long)
        #expect(frame([(short, 0.8), (long, 0.75)], read: ["14/130"]).confirmed == short)
    }

    @Test func cardMustBeWithin20OfTheBest() {
        #expect(frame([(a, 0.81), (b, 0.60)], read: ["2/198"]).confirmed == nil)
        #expect(frame([(a, 0.79), (b, 0.60)], read: ["2/198"]).confirmed == b)
    }
}

struct AcceptByArtwork {
    @Test func fourFramesInARow() {
        var run = Run()
        let events = run.feed(frame([(a, 0.75), (b, 0.69)]), times: 10)
        #expect(events.map(\.0) == [4])
        #expect(events.map(\.1) == [.accept(a, how: .artwork)])
    }

    @Test func needsSimilarityAndMargin() {
        var run = Run()
        #expect(run.events(frame([(a, 0.69), (b, 0.5)]), times: 20) == [])
        run = Run()
        #expect(run.events(frame([(a, 0.75), (b, 0.71)]), times: 11) == [])
    }

    @Test func aWeakFrameBreaksTheStreak() {
        var run = Run()
        #expect(run.events(frame([(a, 0.75), (b, 0.6)]), times: 3) == [])
        #expect(run.events(frame([(a, 0.65), (b, 0.5)])) == [])
        #expect(run.events(frame([(a, 0.75), (b, 0.6)]), times: 3) == [])
    }

    @Test func aNumberReadTwiceThatIsNotThisCardsBlocksIt() {
        var run = Run()
        #expect(run.events(frame([(a, 0.9), (b, 0.6)], read: ["9/198"])) == [])
        #expect(run.events(frame([(a, 0.9), (b, 0.6)], read: ["9/198"])) == [])
        #expect(run.events(frame([(a, 0.9), (b, 0.6)]), times: 10) == [])
    }

    @Test func aNumberReadOnceDoesNot() {
        var run = Run()
        #expect(run.events(frame([(a, 0.9), (b, 0.6)], read: ["9/198"])) == [])
        #expect(run.events(frame([(a, 0.9), (b, 0.6)]), times: 3) == [.accept(a, how: .artwork)])
    }

    @Test func aPromoCodeBlocksAtOnce() {
        var run = Run()
        #expect(run.events(frame([(a, 0.9), (b, 0.6)], read: ["SVP 9"])) == [])
        #expect(run.events(frame([(a, 0.9), (b, 0.6)]), times: 10) == [])
    }
}

struct AcceptByNumberOnly {
    private let read = frame([(c, 0.65), (b, 0.64)], read: ["SVP 1"])

    @Test func sameCodeThreeTimes() {
        var run = Run(numberOnly: ["SVP 1": promo])
        let events = run.feed(read, times: 10)
        #expect(events.map(\.0) == [3])
        #expect(events.map(\.1) == [.accept(promo, how: .numberOnly)])
    }

    @Test func notWithACloseRivalReading() {
        var run = Run(numberOnly: ["SVP 1": promo])
        #expect(run.events(frame([(c, 0.65), (b, 0.64)], read: ["SVP 7"]), times: 2) == [])
        #expect(run.events(read, times: 5) == [])
        #expect(run.events(read) == [.accept(promo, how: .numberOnly)])  // three times as often as the rival
    }

    @Test func notWithAClearArtworkMatch() {
        var run = Run(numberOnly: ["SVP 1": promo])
        #expect(run.events(frame([(c, 0.8), (b, 0.6)], read: ["SVP 1"]), times: 10) == [])
    }
}

struct AskTheUser {
    @Test func lookalikesTiedFor12Frames() {
        var run = Run()
        let events = run.feed(frame([(a, 0.8), (b, 0.78), (c, 0.5)]), times: 30)
        #expect(events.map(\.0) == [12])
        #expect(events.map(\.1) == [.choose([a, b])])
    }

    @Test func twoCardsWithTheSameArtworkAndNumber() {
        let reprint = card("r", printed: "1/198")
        var run = Run()
        let same = frame([(a, 0.9), (reprint, 0.9)], read: ["1/198"])
        #expect(run.events(same, times: 10) == [.choose([a, reprint])])
        run.tracker.picked(reprint)
        #expect(run.events(same, times: 10) == [])
    }
}

struct CardIsGone {
    private let good = frame([(a, 0.9), (b, 0.6)], read: ["1/198"])

    @Test func theSameCardCanThenBeScannedAgain() {
        var run = Run()
        #expect(run.events(good) == [.accept(a, how: .number)])
        #expect(run.events(empty, times: 4) == [])
        #expect(run.events(good) == [])
        #expect(run.events(empty, times: 5) == [])
        #expect(!run.tracker.present)
        #expect(run.events(good) == [.accept(a, how: .number)])
    }

    @Test func anUndecidedCardThatStayed8FramesIsAbandoned() {
        let vague = frame([(a, 0.65), (b, 0.64)])
        var run = Run()
        #expect(run.events(vague, times: 8) == [])
        #expect(run.tracker.undecided && run.tracker.present)
        let events = run.feed(empty, times: 20)
        #expect(events.map(\.0) == [5])
        #expect(events.map(\.1) == [.abandoned])

        #expect(run.events(vague, times: 7) == [])
        #expect(run.events(empty, times: 20) == [])
    }

    @Test func aDecidedCardIsNotAbandoned() {
        var run = Run()
        #expect(run.events(good, times: 20).count == 1)
        #expect(run.events(empty, times: 20) == [])
    }
}

struct UnknownNumber {
    @Test func readTwiceFromASetSizeThatIsNotIndexed() {
        var run = Run()
        let r = frame([(a, 0.65), (b, 0.64)], read: ["12/77"])
        #expect(run.events(r) == [])
        #expect(run.tracker.unknownNumber(setSizes: [198]) == nil)
        #expect(run.events(r) == [])
        #expect(run.tracker.unknownNumber(setSizes: [198]) == "12/77")
        #expect(run.tracker.unknownNumber(setSizes: [77, 198]) == nil)
    }
}

struct ShowsOther {
    @Test func notForTheCardAlreadyReported() {
        var run = Run()
        _ = run.events(frame([(a, 0.75), (b, 0.60)], read: ["1/198"]))
        #expect(!run.tracker.showsOther)
        _ = run.events(frame([(a, 0.75), (b, 0.60)]))
        #expect(!run.tracker.showsOther)
    }

    @Test func forAnotherCardSwappedInAtOnce() {
        var run = Run()
        _ = run.events(frame([(a, 0.75), (b, 0.60)], read: ["1/198"]))
        _ = run.events(frame([(c, 0.80), (b, 0.60)]))
        #expect(run.tracker.showsOther)
    }
}

struct CardsWithTheSameArtwork {
    private let reprint = card("r", printed: "1/130")

    private func shared(read: [String] = []) -> FrameResult {
        var r = frame([(a, 0.9), (b, 0.6)], read: read)
        r.sharing = [reprint]
        r.confirmed = CardRecognizer.confirm(r)
        return r
    }

    @Test func artworkAloneAsksWhich() {
        var run = Run()
        let events = run.feed(shared(), times: 30)
        #expect(events.map(\.0) == [12])
        #expect(events.map(\.1) == [.choose([a, reprint])])
    }

    @Test func theNumberDecidesAlsoForACardThatIsNotAmongTheMatches() {
        var run = Run()
        #expect(run.events(shared(read: ["1/130"])) == [.accept(reprint, how: .number)])
        #expect(run.events(shared(), times: 20) == [])
    }

    @Test func sameArtworkAndNumberAsksEvenWhenOneIsBehind() {
        let stamped = card("s", printed: "1/198")
        var r = frame([(a, 0.9), (stamped, 0.8)], read: ["1/198"])
        r.sharing = [stamped]
        var run = Run()
        #expect(run.events(r) == [.choose([a, stamped])])
    }

    @Test func aCardThatOneWithoutAPictureRepeatsIsNeverAcceptedByArtwork() {
        let original = Card(id: "en/o", name: "o", number: "1", setID: "s", setName: "Set", official: 198, refs: ["o"],
                            printed: "4/198", reprinted: true)
        var run = Run()
        #expect(run.events(frame([(original, 0.9), (b, 0.6)]), times: 30).first == .choose([original]))
        run = Run()
        #expect(run.events(frame([(original, 0.9), (b, 0.6)], read: ["4/198"])) == [.accept(original, how: .number)])
    }

    @Test func aNumberSpeaksAgainstACardWhoseOwnCannotBeRead() {
        let bare = card("bare")
        var run = Run()
        #expect(run.events(frame([(bare, 0.9), (b, 0.6)], read: ["5/102"]), times: 10) == [])
    }
}

struct TheStamp {
    private func copy(_ id: String, stamped: Bool, printed: String = "4/102") -> Card {
        Card(id: "en/\(id)", name: "z", number: id, setID: "s", setName: "Set", official: 102, refs: [id], printed: printed, stamped: stamped)
    }

    private var original: Card { copy("o", stamped: false) }
    private var reprint: Card { copy("r", stamped: true) }
    private var later: Card { copy("l", stamped: true) }

    private func seen(_ cards: [Card], stamp: Bool, read: [String] = []) -> FrameResult {
        var r = frame(cards.map { ($0, 0.9) }, read: read)
        r.stamped = stamp
        r.sharing = Array(cards.dropFirst())
        return r
    }

    @Test(arguments: [["4/102"], []])
    func seenTwiceItAcceptsTheReprint(read: [String]) {
        var run = Run()
        let events = run.feed(seen([original, reprint], stamp: true, read: read), times: 20)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.accept(reprint, how: read.isEmpty ? .artwork : .number)])
    }

    @Test func notSeenNeverAcceptsTheOriginal() {
        var run = Run()
        #expect(run.events(seen([original, reprint], stamp: false, read: ["4/102"]), times: 20) == [.choose([original, reprint])])
        run = Run()
        #expect(run.events(seen([original, reprint], stamp: false), times: 20) == [.choose([original, reprint])])
    }

    @Test func seenOnceItStillAsks() {
        var run = Run()
        #expect(run.events(seen([original, reprint], stamp: true, read: ["4/102"])) == [])
        #expect(run.events(seen([original, reprint], stamp: false, read: ["4/102"])) == [.choose([original, reprint])])
    }

    @Test func asksBetweenTwoStampedCards() {
        var run = Run()
        #expect(run.events(seen([original, reprint, later], stamp: true, read: ["4/102"]), times: 20) == [.choose([reprint, later])])
        run = Run()
        #expect(run.events(seen([original, reprint, later], stamp: true), times: 20) == [.choose([reprint, later])])
    }

    @Test func anotherCardsStampDoesNotCount() {
        let other = copy("x", stamped: false, printed: "5/102"), again = copy("y", stamped: true, printed: "5/102")
        var run = Run()
        #expect(run.events(seen([original, reprint], stamp: true)) == [])
        #expect(run.events(seen([other, again], stamp: true, read: ["5/102"])) == [])
        #expect(run.events(seen([other, again], stamp: true, read: ["5/102"])) == [.accept(again, how: .number)])
    }
}
