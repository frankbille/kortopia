import Testing
@testable import CardScanner

func card(_ id: String, printed: String? = nil, pictured: Bool = true, language: String = "en") -> Card {
    Card(id: "\(language)/\(id)", name: id, number: id, setID: "s", setName: "Set", official: 198, pictured: pictured, printed: printed)
}

/// A made-up frame: cards with their similarity, best first within each language, the numbers read, and what the text is written with.
/// - Parameters:
///   - sharing: cards that all have the same artwork.
///   - names: what is written at the top of the card.
///   - byNumber: cards found by their four-digit printed number, with their own similarity to the frame.
///   - lookedUp: cards found by any read printed number, with their own similarity; for the choices only.
///   - twin: for a card, any card in the other kind of Chinese with the same printed number, and its similarity to the frame.
///   - likeness: a card's own similarity to the frame, for one that isn't among the matches.
private func frame(_ found: [(Card, Float)], read: [String] = [], sharing: [Card] = [], script: CardScript? = nil, names: [String] = [],
                   byNumber: [(Card, Float)] = [], lookedUp: [(Card, Float)] = [], gemPack: [String] = [], twin: (Card) -> (Card, Float)? = { _ in nil }, likeness: (Card) -> Float? = { _ in nil }) -> FrameResult {
    var inOrder: [String] = [], r = FrameResult()
    for (card, _) in found where !inOrder.contains(card.language) { inOrder.append(card.language) }
    func others(_ card: Card) -> [Card] { sharing.contains(card) ? sharing.filter { $0 != card } : [] }
    var languages = Languages(inOrder.map { name in found.filter { $0.0.language == name }.map { Candidate(card: $0.0, similarity: $0.1) } })
    languages.printed = read
    languages.gemPackPrinted = gemPack
    languages.numberMatches = byNumber.map { NumberMatch(candidate: Candidate(card: $0.0, similarity: $0.1), confirms: true) }
        + lookedUp.map { NumberMatch(candidate: Candidate(card: $0.0, similarity: $0.1), confirms: false) }
    languages.sharing = languages.top.map { others($0.card) } ?? []
    if languages.needsScript { languages.script = script }
    languages.settle(into: &r, sharing: others, twin: twin, likeness: likeness)
    languages.findPicture(into: &r, setSizes: [98, 24, 165, 198], sharing: others) { names }
    return r
}

private let a = card("a", printed: "1/198"), b = card("b", printed: "2/198"), c = card("c", printed: "3/198")
private let promo = card("p", printed: "SVP 1", pictured: false)
private let empty = frame([(c, 0.3)])

private struct Run {
    var tracker = ScanTracker()
    var numberOnly: [String: Card] = [:]
    var setSizes: Set<Int> = [98, 24, 165, 198]

    /// Events other than `.none`, with the frame (from 1) they came on.
    mutating func feed(_ r: FrameResult, times: Int = 1) -> [(Int, ScanTracker.Event)] {
        (1...times).compactMap { i in
            let e = tracker.feed(r, numberOnly: numberOnly, setSizes: setSizes, now: Double(i))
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

    /// A card found by its printed number counts though the picture search had other cards on top, as Gem Pack numbers do.
    @Test func aCardFoundByItsNumberCountsThoughNotAmongTheMatches() {
        let gem = card("g", printed: "2607/7", language: "zh-cn"), other = card("o", printed: "1/198", language: "ja")
        let cn = card("c", printed: "3/198", language: "zh-cn")
        // The number lookup found the card at 0.72, within numberBehind of the best match; the text says simplified Chinese.
        let r = frame([(other, 0.77), (cn, 0.60)], read: ["2607/7", "2607"], script: .simplified, byNumber: [(gem, 0.72)])
        #expect(r.confirmed == gem)
        // Too far behind the best match, even the number doesn't confirm it.
        #expect(frame([(other, 0.77), (cn, 0.60)], read: ["2607/7", "2607"], script: .simplified, byNumber: [(gem, 0.50)]).confirmed == nil)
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
        // The number still blocks the artwork accept. No card in the data has it, so there is no question with
        // only wrong cards either: what main says stands, which is nothing here (the set size is known).
        #expect(run.events(frame([(a, 0.9), (b, 0.6)], read: ["9/198"]), times: 2) == [])
        #expect(run.events(frame([(a, 0.9), (b, 0.6)]), times: 20) == [])
        #expect(run.tracker.unknownNumber(setSizes: run.setSizes) == nil)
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

/// How many frames of the camera it took, for every kind of answer.
struct TheLastAttempt {
    @Test func aQuestion() {
        var run = Run()
        let lookalikes = frame([(a, 0.9), (b, 0.9)])
        #expect(run.feed(lookalikes, times: 20).map(\.0) == [12])
        #expect(run.tracker.lastAttempt.frames == 12 && run.tracker.lastAttempt.ms == 11)
    }

    @Test func aQuestionAboutTheSameArtworkAndNumber() {
        var run = Run()
        let reprint = card("r", printed: "1/198")
        #expect(run.events(frame([(a, 0.9), (reprint, 0.9)], read: ["1/198"])) == [.choose([a, reprint])])
        #expect(run.tracker.lastAttempt.frames == 1)
    }

    @Test func givingUpCountsTheFramesWithTheCard() {
        var run = Run()
        _ = run.events(frame([(a, 0.9), (b, 0.6)], read: ["1/198"]))
        _ = run.events(empty, times: 5)
        #expect(run.events(frame([(a, 0.65), (b, 0.64)]), times: 11) == [])
        #expect(run.events(empty, times: 5) == [.abandoned])
        #expect(run.tracker.lastAttempt.frames == 11)
    }

    @Test func aCardGoneTooSoonLeavesTheLastOne() {
        var run = Run()
        _ = run.events(frame([(a, 0.9), (b, 0.6)], read: ["1/198"]))
        _ = run.events(empty, times: 5)
        _ = run.events(frame([(a, 0.65), (b, 0.64)]), times: 3)
        #expect(run.events(empty, times: 5) == [])
        #expect(run.tracker.lastAttempt.frames == 1)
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

    /// A bare number has no line, so it says nothing about a set size.
    @Test func aBareNumberSaysNothingAboutASet() {
        var run = Run()
        _ = run.events(frame([(a, 0.65), (b, 0.64)], read: ["101"]), times: 2)
        #expect(run.tracker.unknownNumber(setSizes: [198]) == nil)
    }

    /// Gem Packs 1 to 3 file their cards under a bare number and print no set size, so the digits after the line vary
    /// from card to card and say nothing about a set either. Read with four digits before the line, the number is marked.
    @Test func theDigitsAfterTheLineOnABareNumberedCardSayNothing() {
        var run = Run()
        _ = run.events(frame([(a, 0.65), (b, 0.64)], read: ["103/9", "103"], gemPack: ["103/9", "103"]), times: 2)
        #expect(run.tracker.unknownNumber(setSizes: [198]) == nil)
        // Read as an ordinary number with three digits before the line, the same reading looks like a set that isn't there.
        run = Run()
        _ = run.events(frame([(a, 0.65), (b, 0.64)], read: ["103/9", "103"]), times: 2)
        #expect(run.tracker.unknownNumber(setSizes: [198]) == "103/9")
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
        frame([(a, 0.9), (b, 0.6)], read: read, sharing: [a, reprint])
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
        let original = Card(id: "en/o", name: "o", number: "1", setID: "s", setName: "Set", official: 198,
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
        Card(id: "en/\(id)", name: "z", number: id, setID: "s", setName: "Set", official: 102, printed: printed, stamped: stamped)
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

/// The same artwork is printed in several languages, often with the same number.
struct SeveralLanguages {
    private let en = card("x", printed: "7/165"), ja = card("x", printed: "7/165", language: "ja")
    private let tw = card("x", printed: "7/165", language: "zh-tw"), cn = card("x", printed: "7/165", language: "zh-cn")

    private func shown(_ found: [(Card, Float)], read: [String] = [], script: CardScript? = nil) -> FrameResult {
        frame(found, read: read, sharing: found.filter { $0.1 >= 0.9 }.map(\.0), script: script)
    }

    @Test func aNumberThatOnlyOneLanguageHasDecides() {
        let other = card("y", printed: "12/198")
        var run = Run()
        let r = shown([(ja, 0.95), (other, 0.93)], read: ["12/198"])
        #expect(!r.severalLanguages && r.otherLanguages.contains(ja))
        #expect(run.events(r) == [.accept(other, how: .number)])
    }

    @Test(arguments: [(CardScript.latin, "en"), (.japanese, "ja"), (.traditional, "zh-tw")])
    func withTheSameNumberTheTextDecides(script: CardScript, language: String) {
        var run = Run()
        let events = run.events(shown([(ja, 0.95), (tw, 0.94), (en, 0.93)], read: ["7/165"], script: script))
        #expect(events == [.accept([en, ja, tw].first { $0.language == language }!, how: .number)])
    }

    @Test func withoutTheTextItAsksAndNeverGuesses() {
        var run = Run()
        let events = run.feed(shown([(ja, 0.95), (tw, 0.80), (en, 0.79)], read: ["7/165"]), times: 30)
        #expect(events.map(\.0) == [12])
        #expect(events.map(\.1) == [.choose([ja, tw, en])])
    }

    @Test func theArtworkAloneNeverSaysWhichLanguage() {
        var run = Run()
        #expect(run.events(shown([(ja, 0.95), (tw, 0.90)]), times: 30) == [.choose([ja, tw])])
        run = Run()
        let another = card("y", printed: "8/165", language: "ja")
        #expect(run.events(shown([(ja, 0.95), (another, 0.6), (tw, 0.90)], script: .japanese), times: 30) == [.accept(ja, how: .artwork)])
    }

    /// Too few characters were read to say which of the two it is.
    @Test func theTwoKindsOfChineseAreAskedAbout() {
        var run = Run()
        #expect(run.events(shown([(tw, 0.95), (cn, 0.94)], read: ["7/165"], script: .chinese), times: 30).first == .choose([tw, cn]))
    }

    /// A card in the other kind of Chinese has the same printed number, but isn't among the matches: the number can't say which of the two it is.
    @Test func aTwinInTheOtherKindOfChineseBlocksTheNumber() {
        var run = Run()
        // The twin is not among the candidates; only the index lookup finds it.
        let r = frame([(tw, 0.95)], read: ["7/165"], script: .chinese, twin: { card in
            card.id == tw.id ? (cn, 0.94) : nil
        })
        #expect(r.severalLanguages && r.confirmed == nil)
        #expect(r.candidates.map(\.card) == [tw] && r.sharing == [cn])
        let events = run.feed(r, times: 30)
        #expect(events.map(\.0) == [12])
        #expect(events.map(\.1) == [.choose([tw, cn])])
    }

    /// A reprint nearly as alike is on top, but the number read is the other card's. The twin is asked for the card
    /// whose number was read, not the top match: the reprint's number has no twin, the read card's does.
    @Test func aReprintOnTopDoesNotHideTheTwinsNumber() {
        // A reprint of tw's picture with another number, nearly as alike.
        let reprint = card("rp", printed: "8/165", language: "zh-tw")
        var run = Run()
        // The reprint is on top; tw is close behind. The number read is tw's, not the reprint's.
        // The twin of tw (cn) blocks the number; the reprint has no twin.
        let r = frame([(reprint, 0.96), (tw, 0.95)], read: ["7/165"], script: .chinese, twin: { card in
            card.id == tw.id ? (cn, 0.94) : nil
        })
        #expect(r.severalLanguages && r.confirmed == nil)
        let events = run.feed(r, times: 30)
        // The read card first, then the reprint on top and the twin: the picture matches stay among the choices.
        #expect(events.map(\.1) == [.choose([tw, reprint, cn])])
    }

    /// A twin whose own picture is clearly further from the frame than the top card's is ruled out: the number decides.
    @Test func aTwinFarBehindIsRuledOut() {
        var run = Run()
        // The twin's similarity is more than numberBehind (0.20) behind the top card's.
        let r = frame([(tw, 0.95)], read: ["7/165"], script: .chinese, twin: { card in
            card.id == tw.id ? (cn, 0.70) : nil
        })
        #expect(!r.severalLanguages && r.confirmed == tw)
        #expect(run.events(r) == [.accept(tw, how: .number)])
    }

    /// No card in the other kind with the same artwork and number: the number decides as before.
    @Test func noTwinInTheOtherKindStillAcceptsByNumber() {
        // The same artwork in the same kind of Chinese, but another number and name.
        let sameKind = card("y", printed: "8/165", language: "zh-tw")
        var run = Run()
        #expect(run.events(frame([(tw, 0.95)], read: ["7/165"], sharing: [tw, sameKind], script: .chinese)) == [.accept(tw, how: .number)])
        // The same artwork in the other kind, but another number and name.
        let otherNumber = card("y", printed: "8/165", language: "zh-cn")
        run = Run()
        #expect(run.events(frame([(tw, 0.95)], read: ["7/165"], sharing: [tw, otherNumber], script: .chinese)) == [.accept(tw, how: .number)])
        // Nothing with the same artwork at all.
        run = Run()
        #expect(run.events(frame([(tw, 0.95)], read: ["7/165"], sharing: [tw], script: .chinese)) == [.accept(tw, how: .number)])
    }

    /// Versions of one card (same set, language and name) whose numbers are easily mixed up: the number decides only
    /// when the picture agrees too, and a rival's number read in any frame gives the question instead.
    @Test func easilyMixedUpNumbersNeedThePictureToo() {
        let version1 = Card(id: "zh-tw/v1", name: "宝可梦", number: "v1", setID: "s", setName: "Set", official: 165, printed: "7/165")
        let version2 = Card(id: "zh-tw/v2", name: "宝可梦", number: "v2", setID: "s", setName: "Set", official: 165, printed: "8/165")
        // Accept at a clear lead: the read card ahead of its rival, the number read twice, no rival number read.
        var run = Run()
        let clear = frame([(version1, 0.95), (version2, 0.90)], read: ["7/165"], sharing: [version1, version2], script: .chinese)
        #expect(run.events(clear) == [])
        #expect(run.events(clear) == [.accept(version1, how: .number)])
        // Ask when a rival's number was also read, and never again while the card stays.
        run = Run()
        let both = frame([(version1, 0.95), (version2, 0.90)], read: ["7/165", "8/165"], sharing: [version1, version2], script: .chinese)
        #expect(run.events(both, times: 40) == [.choose([version1, version2])])
    }

    /// Even when the number was read in every frame and the pictures are nearly tied, the versions are asked about:
    /// a misread digit must never decide between them.
    @Test func tiedPicturesAreAskedAboutThoughTheNumberWasReadEveryFrame() {
        let version1 = Card(id: "zh-cn/v1", name: "宝可梦", number: "v1", setID: "s", setName: "Set", official: 0, printed: "101")
        let version2 = Card(id: "zh-cn/v2", name: "宝可梦", number: "v2", setID: "s", setName: "Set", official: 0, printed: "102")
        var run = Run()
        // 0.95 against 0.948, the number read in every frame: ask at the second frame, and only once.
        let r = frame([(version1, 0.95), (version2, 0.948)], read: ["101/9", "101"], sharing: [version1, version2], script: .simplified, gemPack: ["101/9", "101"])
        let events = run.feed(r, times: 40)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.choose([version1, version2])])
    }

    /// The versions are asked about only once for the card in view, also after the user picked another version.
    @Test func theVersionsAreAskedOnlyOnce() {
        let version1 = Card(id: "zh-cn/v1", name: "宝可梦", number: "v1", setID: "s", setName: "Set", official: 0, printed: "101")
        let version2 = Card(id: "zh-cn/v2", name: "宝可梦", number: "v2", setID: "s", setName: "Set", official: 0, printed: "102")
        var run = Run()
        // Both numbers read in every frame: ask, and never again while the card stays.
        let both = frame([(version1, 0.95), (version2, 0.948)], read: ["101/9", "101", "102/9", "102"], sharing: [version1, version2], script: .simplified)
        let events = run.feed(both, times: 40)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.choose([version1, version2])])
        // After the user picked the other version, still nothing, and the pick isn't overridden.
        run.tracker.picked(version2)
        #expect(run.events(both, times: 40) == [])
    }

    /// A reprint with the same number in another set is among the choices when there are versions in its own set.
    @Test func aReprintIsAmongTheChoicesWithVersions() {
        let version1 = Card(id: "zh-cn/v1", name: "宝可梦", number: "v1", setID: "s", setName: "Set", official: 0, printed: "101")
        let version2 = Card(id: "zh-cn/v2", name: "宝可梦", number: "v2", setID: "s", setName: "Set", official: 0, printed: "102")
        let reprint = Card(id: "zh-cn/r", name: "宝可梦", number: "r", setID: "other", setName: "Other", official: 0, printed: "101")
        var run = Run()
        let r = frame([(version1, 0.95), (version2, 0.94), (reprint, 0.93)], read: ["101/9", "101"], sharing: [version1, version2, reprint], script: .simplified)
        #expect(run.events(r, times: 40) == [.choose([version1, reprint, version2])])
    }

    /// Six versions with nearly the same picture, the right one fifth in likeness, its number read in every frame.
    /// The lookup by number finds it, though it isn't among the three best matches, and the app asks about it,
    /// with the read card first, instead of saying nothing.
    @Test func aCardFoundByItsNumberIsAskedAboutThoughFifthInLikeness() {
        let versions = (1...6).map { Card(id: "zh-cn/v\($0)", name: "宝可梦", number: "v\($0)", setID: "s", setName: "Set", official: 0, printed: "10\($0)") }
        let right = versions[4]  // printed "105"
        let likeness = versions.enumerated().map { ($0.element, 0.95 - 0.01 * Float($0.offset)) }
        var run = Run()
        let found = frame(likeness, read: ["105/9", "105"], sharing: versions, script: .chinese,
                          byNumber: [(right, 0.91)], gemPack: ["105/9", "105"])
        let events = run.feed(found, times: 40)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.choose([right, versions[0], versions[1], versions[2], versions[3], versions[5]])])
        // Without the confirming lookup the read card is still among the choices: the app asks, with it first,
        // instead of saying nothing though the number is read in every frame. The number was read with four digits
        // before the line, so no message about a set that isn't there is shown.
        run = Run()
        let blind = frame(likeness, read: ["105/9", "105"], sharing: versions, script: .chinese,
                          lookedUp: [(right, 0.91)], gemPack: ["105/9", "105"])
        let blindEvents = run.feed(blind, times: 40)
        #expect(blindEvents.map(\.0) == [12])
        #expect(blindEvents.map(\.1) == [.choose([right, versions[0], versions[1], versions[2], versions[3], versions[5]])])
    }

    /// The text says which kind of Chinese it is, so a twin doesn't hold the number back.
    @Test(arguments: [CardScript.traditional, .simplified])
    func theTextStillDecidesBetweenTheKinds(script: CardScript) {
        var run = Run()
        let expected = script == .traditional ? tw : cn
        #expect(run.events(shown([(tw, 0.95), (cn, 0.94)], read: ["7/165"], script: script)) == [.accept(expected, how: .number)])
    }

    /// A twin nearly as alike as the card whose number was read is among the choices, also when its picture is a poorer match.
    @Test func aTwinNearTheReadCardIsAmongTheChoices() {
        var run = Run()
        // The twin is not among the candidates; its similarity (0.88) is within twinMargin (0.10) of the read card's (0.95).
        let r = frame([(tw, 0.95)], read: ["7/165"], script: .chinese, twin: { card in
            card.id == tw.id ? (cn, 0.88) : nil
        })
        #expect(r.severalLanguages && r.confirmed == nil)
        #expect(r.candidates.map(\.card) == [tw] && r.sharing == [cn])
        let events = run.feed(r, times: 30)
        #expect(events.map(\.0) == [12])
        #expect(events.map(\.1) == [.choose([tw, cn])])
    }

    /// An unrelated card with the same number, clearly further from the frame than the read card, doesn't hold the number back.
    @Test func anUnrelatedCardWithTheSameNumberDoesNotBlock() {
        var run = Run()
        // 0.60 against the read card's 0.78: further behind than twinMargin, so it is no twin.
        let r = frame([(tw, 0.78)], read: ["7/165"], script: .chinese, twin: { card in
            card.id == tw.id ? (cn, 0.60) : nil
        })
        #expect(!r.severalLanguages && r.confirmed == tw)
        #expect(run.events(r) == [.accept(tw, how: .number)])
    }

    /// The twin is compared with the read card's own likeness, not the top match's: top 0.95, read card 0.76, twin 0.74 asks.
    @Test func aTwinNearTheReadCardBlocksEvenWhenAnotherCardIsOnTop() {
        let reprint = card("rp", printed: "8/165", language: "zh-tw")
        var run = Run()
        let r = frame([(reprint, 0.95), (tw, 0.76)], read: ["7/165"], script: .chinese, twin: { card in
            card.id == tw.id ? (cn, 0.74) : nil
        })
        #expect(r.severalLanguages && r.confirmed == nil)
        let events = run.feed(r, times: 30)
        #expect(events.map(\.1) == [.choose([tw, reprint, cn])])
    }

    /// When the text couldn't be read at all, a twin with the same number is still among the choices.
    @Test func aTwinIsAmongTheChoicesWhenTheTextCouldNotBeRead() {
        var run = Run()
        let r = frame([(tw, 0.95)], read: ["7/165"], script: nil, twin: { card in
            card.id == tw.id ? (cn, 0.94) : nil
        })
        #expect(r.severalLanguages && r.confirmed == nil)
        #expect(r.sharing.contains(cn))
        let events = run.feed(r, times: 30)
        #expect(events.map(\.1) == [.choose([tw, cn])])
    }

    /// Cards in other languages are never twins, and a Chinese text read on them changes nothing.
    @Test func cardsInOtherLanguagesAreNotTwins() {
        // An English card with the same artwork and number.
        var run = Run()
        #expect(run.events(frame([(tw, 0.95)], read: ["7/165"], sharing: [tw, en], script: .chinese)) == [.accept(tw, how: .number)])
        // A Japanese one.
        run = Run()
        #expect(run.events(frame([(tw, 0.95)], read: ["7/165"], sharing: [tw, ja], script: .chinese)) == [.accept(tw, how: .number)])
        // Chinese read on cards that aren't Chinese: as before, none of them is accepted.
        run = Run()
        let r = frame([(en, 0.95), (ja, 0.94)], read: ["7/165"], sharing: [en, ja], script: .chinese)
        #expect(r.foreign)
        #expect(run.events(r, times: 30) == [])
    }

    /// Most cards in simplified Chinese aren't known, and have the artwork of one that is.
    @Test(arguments: [(CardScript?.none, true), (.chinese, true), (.traditional, false)])
    func outsideEnglishTheArtworkNeedsTheText(script: CardScript?, asks: Bool) {
        var run = Run()
        let other = card("y", printed: "8/165", language: "zh-tw")
        #expect(run.events(shown([(tw, 0.95), (other, 0.6)], script: script), times: 30) == [asks ? .choose([tw]) : .accept(tw, how: .artwork)])
    }

    /// A set is numbered alike in Japanese and Chinese, and this card may be from the one that isn't there.
    @Test(arguments: [(CardScript?.none, true), (.chinese, false), (.traditional, false)])
    func soDoesTheNumber(script: CardScript?, asks: Bool) {
        var run = Run()
        #expect(run.events(shown([(tw, 0.95)], read: ["7/165"], script: script), times: 30) == [asks ? .choose([tw]) : .accept(tw, how: .number)])
        run = Run()
        #expect(run.events(shown([(tw, 0.95)], read: ["7/165"], script: .japanese), times: 30) == [])
    }

    @Test func aNumberOutsideEnglishNeedsAMuchAlikeCard() {
        let alike = ["p", "q", "r"].map { card($0, printed: "9/70", language: "ja") }
        let far = frame(alike.map { ($0, 0.8) } + [(ja, 0.79)], read: ["7/165"], script: .japanese)
        #expect(far.confirmed == nil)
        #expect(frame(alike.prefix(2).map { ($0, 0.8) } + [(ja, 0.79)], read: ["7/165"], script: .japanese).confirmed == ja)
    }

    @Test func simplifiedChineseIsNotTakenForTraditional() {
        var run = Run()
        #expect(run.events(shown([(tw, 0.95)], script: .simplified), times: 30) == [])
    }

    @Test func aCardInALanguageThatIsNotThereIsNoCard() {
        var run = Run()
        let r = shown([(en, 0.95)], script: .japanese)
        #expect(r.foreign && r.candidates.isEmpty)
        #expect(run.events(r, times: 30) == [])
        #expect(run.tracker.present)
    }

    @Test func theSameCardInAnotherLanguageRightAfter() {
        var run = Run()
        #expect(run.events(shown([(en, 0.95), (ja, 0.94)], read: ["7/165"], script: .latin)) == [.accept(en, how: .number)])
        #expect(run.events(shown([(en, 0.95), (ja, 0.94)]), times: 30) == [])
        #expect(run.events(shown([(en, 0.95), (ja, 0.94)], read: ["7/165"], script: .japanese)) == [.accept(ja, how: .number)])
    }

    @Test func theTextIsReadUntilItWasTheSameTwice() {
        var run = Run()
        let r = shown([(ja, 0.80), (tw, 0.79)], script: .japanese)
        #expect(run.tracker.script == nil)
        _ = run.events(r)
        #expect(run.tracker.script == nil)
        _ = run.events(r)
        #expect(run.tracker.script == .japanese)
        _ = run.events(empty, times: 5)
        #expect(run.tracker.script == nil)
    }

    @Test func textSaysWhatItIsWrittenWith() {
        #expect(CardScript(of: ["Flip a coin. If heads, draw a card.", "This attack does 20 more damage."]) == .latin)
        #expect(CardScript(of: ["コインを1回投げオモテなら", "HP 120"]) == .japanese)
        // Too little of it, as when Chinese is misread.
        #expect(CardScript(of: ["000 た下幸自己お日店 180"]) == nil && CardScript(of: ["6×2 MA、KERCHRO ITO 20"]) == nil)
        #expect(CardScript(of: ["擲1次硬幣若為正面則從牌庫抽出", "HP 120"]) == .traditional)
        #expect(CardScript(of: ["掷1次硬币若为正面则从牌库抽出", "HP 120"]) == .simplified)
        #expect(CardScript(of: ["受到正面攻方受到正面攻方"]) == .chinese)
        #expect(CardScript(of: ["HP 120"]) == nil)
        #expect(CardScript(of: []) == nil)
    }
}

/// A card that isn't in the data, in a language that only has a few others. Their sets are often of the same size, so its number fits one of them.
struct PictureKnownInAnotherLanguage {
    private let known = card("bird", printed: "24/98", language: "zh-tw"), japanese = card("bird", printed: "24/98", language: "ja")
    private let wrong = card("fish", printed: "1/24", language: "zh-cn"), far = card("tree", printed: "9/24", language: "zh-cn")

    private func seen(_ similarity: Float = 0.91, read: [String] = ["1/24"], script: CardScript? = .simplified, names: [String] = []) -> FrameResult {
        frame([(known, similarity), (wrong, 0.67)], read: read, script: script, names: names)
    }

    @Test func theNumberOfACardThatLooksLessLikeItIsNoMatch() {
        var run = Run()
        #expect(run.events(seen(), times: 30) == [])
        #expect(run.tracker.foreign == .simplified && run.tracker.samePicture == [known])
    }

    @Test func norIsItsArtwork() {
        var run = Run()
        #expect(run.events(frame([(known, 0.95), (wrong, 0.72), (far, 0.60)], script: .simplified), times: 30) == [])
    }

    /// Its own fingerprint can be from a poorer picture than the one in another language.
    @Test func theNumberCountsUpTo20BehindTheBestOfAllLanguages() {
        var run = Run()
        #expect(run.events(frame([(known, 0.91), (wrong, 0.72)], read: ["1/24"], script: .simplified)) == [.accept(wrong, how: .number)])
        run = Run()
        #expect(run.events(frame([(known, 0.91), (wrong, 0.70)], read: ["1/24"], script: .simplified), times: 30) == [])
    }

    @Test func aLanguageThatHasThePictureHasTheCard() {
        let own = card("own", printed: "2/24", language: "zh-cn")
        var run = Run()
        _ = run.events(frame([(known, 0.91), (own, 0.75)], sharing: [known, own], script: .simplified), times: 30)
        #expect(run.tracker.foreign == nil && run.tracker.samePicture.isEmpty)
    }

    @Test func theLanguageIsOnlyNamedWhenItWasReadTwiceTheSame() {
        var run = Run()
        _ = run.events(seen(script: .simplified))
        #expect(run.tracker.foreign == nil && run.tracker.samePicture.isEmpty)
        _ = run.events(seen(script: .japanese), times: 2)
        #expect(run.tracker.foreign == nil && run.tracker.samePicture.isEmpty)
        _ = run.events(seen(script: .simplified), times: 5)
        #expect(run.tracker.foreign == .simplified)
    }

    /// The number would say that the card is there after all.
    @Test func theNumberIsWaitedForButNotForLong() {
        var run = Run()
        _ = run.events(seen(read: []), times: 11)
        #expect(run.tracker.samePicture.isEmpty && run.tracker.foreign == nil)
        _ = run.events(seen(read: []))
        #expect(run.tracker.samePicture == [known])
    }

    @Test func aFrameThatSaysLittleChangesNothing() {
        var run = Run()
        _ = run.events(seen(), times: 2)
        for script in [CardScript?.none, .chinese] {
            #expect(run.events(seen(script: script), times: 20) == [])
            #expect(run.tracker.foreign == .simplified && run.tracker.samePicture == [known])
        }
        // Both kinds of Chinese can have that number, but the text was read as the one that hasn't got the card.
        #expect(run.events(seen(read: ["24/98"], script: .chinese), times: 20) == [])
        _ = run.events(empty, times: 5)
        #expect(run.tracker.foreign == nil && run.tracker.samePicture.isEmpty)
    }

    @Test func aCardThatOnlyLooksALittleLikeItIsNotItsPicture() {
        var run = Run()
        let other = card("moth", printed: "3/98", language: "zh-tw")
        _ = run.events(frame([(known, 0.83), (other, 0.80), (wrong, 0.62)], read: ["7/24"], script: .simplified), times: 30)
        #expect(run.tracker.samePicture.isEmpty && run.tracker.foreign == nil)
        run = Run()
        _ = run.events(frame([(known, 0.83), (other, 0.77), (wrong, 0.62)], read: ["7/24"], script: .simplified), times: 30)
        #expect(run.tracker.samePicture == [known])
    }

    /// Also when another card is a little more alike.
    @Test func theNameSaysWhichPictureItIs() {
        let bird = Card(id: "zh-tw/b", name: "鐵鳥葉ex", number: "1", setID: "s", setName: "Set", official: 98, printed: "5/98")
        let moth = Card(id: "zh-tw/m", name: "飛蛾", number: "2", setID: "s", setName: "Set", official: 98, printed: "6/98")
        func shown(_ names: [String]) -> [Card] {
            var run = Run()
            _ = run.events(frame([(moth, 0.75), (bird, 0.73), (wrong, 0.62)], read: ["7/24"], script: .simplified, names: names), times: 3)
            return run.tracker.samePicture
        }
        #expect(shown(["基础", "铁鸟叶ex", "HP 220"]) == [bird])
        #expect(shown(["从铁鸟叶进化"]) == [])
        #expect(shown([]) == [])
    }

    @Test func otherLanguagesWithTheSamePictureAreShownToo() {
        var run = Run()
        _ = run.events(frame([(known, 0.91), (japanese, 0.86), (wrong, 0.67)], read: ["1/24"], sharing: [known, japanese], script: .simplified), times: 2)
        #expect(run.tracker.samePicture == [known, japanese])
    }

    @Test func anotherCardRightAfterTakesItsPlace() {
        var run = Run()
        #expect(run.events(frame([(japanese, 0.9)], read: ["24/98"], script: .japanese)) == [.accept(japanese, how: .number)])
        // The card that was found isn't in the hand any more.
        let r = frame([(japanese, 0.91), (wrong, 0.67)], read: ["1/24"], script: .simplified)
        _ = run.events(r)
        #expect(run.tracker.showsOther)
        _ = run.events(r)
        #expect(run.tracker.samePicture == [japanese])
        #expect(run.events(frame([(japanese, 0.9)], read: ["24/98"], script: .japanese)) == [.accept(japanese, how: .number)])
        #expect(run.tracker.samePicture.isEmpty && run.tracker.foreign == nil)
    }

    @Test func aFoundCardWhoseNumberIsNotReadForAMomentIsStillThatCard() {
        var run = Run()
        #expect(run.events(frame([(known, 0.91), (wrong, 0.75)], read: ["1/24"], script: .simplified)) == [.accept(wrong, how: .number)])
        _ = run.events(frame([(known, 0.91), (wrong, 0.75)], script: .simplified), times: 20)
        #expect(run.tracker.samePicture.isEmpty && !run.tracker.showsOther)
    }

    /// The empty table: one of the cards shown is still the best match, but not as alike as a card in view has to be.
    private var table: FrameResult { frame([(known, 0.40), (wrong, 0.30)]) }

    @Test func aWeakMatchIsNotTheCardStillThere() {
        var run = Run()
        _ = run.events(seen(), times: 2)
        _ = run.events(table, times: 4)
        #expect(run.tracker.samePicture == [known] && !run.tracker.present)
        _ = run.events(table)
        #expect(run.tracker.foreign == nil && run.tracker.samePicture.isEmpty)
    }

    @Test func aBlurredFrameInBetweenDoesNotTakeTheMessageAway() {
        var run = Run()
        _ = run.events(seen(), times: 2)
        for _ in 0..<3 {
            _ = run.events(table, times: 4)
            #expect(run.tracker.foreign == .simplified && run.tracker.samePicture == [known])
            _ = run.events(seen(script: nil))
        }
        #expect(run.tracker.present && run.tracker.samePicture == [known])
    }

    @Test(arguments: [0, 1, 20]) func aNewCardRightAfterIsFoundAtOnce(emptyFrames: Int) {
        var run = Run()
        _ = run.events(seen(), times: 2)
        if emptyFrames > 0 { _ = run.events(table, times: emptyFrames) }
        #expect(run.feed(frame([(a, 0.80), (known, 0.40)], read: ["1/198"])).map(\.0) == [1])
        #expect(run.tracker.foreign == nil && run.tracker.samePicture.isEmpty)
    }

    /// Without the text only another number can say that it isn't the card with that picture, and no language is named.
    @Test func theTextCannotBeRead() {
        var run = Run()
        _ = run.events(frame([(japanese, 0.90), (wrong, 0.6)], read: ["30/165"]), times: 2)
        #expect(run.tracker.samePicture.isEmpty)
        _ = run.events(frame([(japanese, 0.90), (wrong, 0.6)], read: ["30/165"]))
        #expect(run.tracker.samePicture == [japanese] && run.tracker.foreign == nil)
    }

    /// One wrong digit, or a set size that nothing has.
    @Test(arguments: ["21/98", "24/165", "30/990"]) func aMisreadNumberSaysNothing(read: String) {
        var run = Run()
        _ = run.events(frame([(japanese, 0.90), (wrong, 0.6)], read: [read]), times: 11)
        #expect(run.tracker.samePicture.isEmpty)
    }

    /// An English card without a picture can only be known by its number.
    @Test func aCardThatIsThereWithoutItsPicture() {
        var run = Run(numberOnly: ["SVP 1": promo])
        let r = frame([(japanese, 0.92), (a, 0.65)], read: ["SVP 1"], script: .latin)
        #expect(run.events(r, times: 2) == [] && run.tracker.samePicture.isEmpty)
        #expect(run.events(r) == [.accept(promo, how: .numberOnly)])
    }
}

/// A card whose number was read never ends without a card, a question or a message. Each way it could end
/// in silence, with a test that fails while it does.
struct NeverSilentWhenANumberIsRead {
    private let versions = (1...6).map { Card(id: "zh-cn/v\($0)", name: "宝可梦", number: "v\($0)", setID: "s", setName: "Set", official: 0, printed: "10\($0)") }
    private var likeness: [(Card, Float)] { versions.enumerated().map { ($0.element, 0.95 - 0.01 * Float($0.offset)) } }

    /// A card found by the read number but far behind the best match is not used: the read number is another
    /// card's, and a question with only wrong cards helps nobody. Within the limit it is asked about, with the
    /// read card first (see aRegularNumberReadTwiceAsksWithTheLookedUpCardFirst).
    @Test func aLookedUpCardTooFarBehindGivesNoQuestion() {
        var run = Run()
        let r = frame(likeness, read: ["105/9", "105"], sharing: versions, script: .chinese,
                      byNumber: [(versions[4], 0.50)], gemPack: ["105/9", "105"])
        #expect(r.readCards.isEmpty)
        #expect(run.events(r, times: 40) == [])
    }

    /// The text rules out the language where the best matches are, and the number read names a card the lookup
    /// found far behind them. That card is not used: the message that the picture is known in another language
    /// stands, instead of a question with a wrong card first.
    @Test func aLookedUpCardTooFarBehindDoesNotHoldBackTheMessage() {
        let gem = card("g", printed: "2607/7", language: "zh-cn"), other = card("o", printed: "1/198", language: "ja")
        let cn = card("c", printed: "3/198", language: "zh-cn")
        // The set size after the line is known, so no message about a set that isn't there is shown.
        var run = Run(setSizes: [7, 98, 198])
        let r = frame([(other, 0.77), (cn, 0.60)], read: ["2607/7", "2607"], script: .simplified,
                      byNumber: [(gem, 0.50)], gemPack: ["2607/7"])
        #expect(run.events(r, times: 40) == [])
        #expect(run.tracker.foreign == .simplified && run.tracker.samePicture == [other])
    }

    /// When the number read is from a set that isn't there, the message about it is shown instead of a question.
    @Test func aMessageShownInsteadOfAQuestion() {
        var run = Run()
        let r = frame([(a, 0.9), (b, 0.6)], read: ["9/77"])
        #expect(run.events(r, times: 40) == [])
        #expect(run.tracker.unknownNumber(setSizes: run.setSizes) == "9/77")
    }

    /// A regular number read twice whose card is outside the three best: looked up in the index, it is asked
    /// about with that card first, though the picture search ranked it fourth.
    @Test func aRegularNumberReadTwiceAsksWithTheLookedUpCardFirst() {
        let cards = (1...5).map { card("c\($0)", printed: "\($0)/165", language: "zh-cn") }
        let truth = cards[3]  // printed "4/165", fourth in the picture
        var run = Run()
        let likeness = cards.enumerated().map { ($0.element, 0.95 - 0.01 * Float($0.offset)) }
        let r = frame(likeness, read: ["4/165"], script: .simplified, lookedUp: [(truth, 0.80)])
        #expect(r.confirmed == nil)
        let events = run.feed(r, times: 40)
        #expect(events.map(\.0) == [12])
        // The looked-up card first, then the picture matches (all within the tie margin here).
        #expect(events.map(\.1) == [.choose([truth, cards[0], cards[1], cards[2], cards[4]])])
        #expect(run.events(r, times: 40) == [])
    }

    /// A looked-up regular number never confirms a card by itself, though its picture is within reach: only the
    /// four-digit lookups may confirm. It is still shown among the choices.
    @Test func aLookedUpRegularNumberNeverConfirms() {
        let top = card("t", printed: "1/165", language: "zh-cn"), other = card("o", printed: "4/165", language: "zh-cn")
        let r = frame([(top, 0.90)], read: ["4/165"], script: .simplified, lookedUp: [(other, 0.85)])
        #expect(r.confirmed == nil)
        #expect(r.readCards.map(\.card) == [other])
    }

    /// Only a card in a language that fits the script that was read is shown: a looked-up card in another
    /// language gives no question, rather than one with only wrong cards.
    @Test func aLookedUpCardInAnotherLanguageGivesNoQuestion() {
        let top = card("t", printed: "1/165", language: "zh-cn"), japanese = card("j", printed: "4/165", language: "ja")
        var run = Run()
        let r = frame([(top, 0.90)], read: ["4/165"], script: .simplified, lookedUp: [(japanese, 0.85)])
        #expect(r.readCards.isEmpty)
        #expect(run.events(r, times: 40) == [])
    }

    /// A rival's number read in an earlier frame blocks the accept and gives the question instead, though every
    /// later frame reads only the read card's number, with a clear lead in the picture. After the question, the
    /// number and the picture agree, so the read card is accepted; the question does not come back.
    @Test func aRivalsNumberReadEarlierBlocksTheAccept() {
        let v1 = Card(id: "zh-tw/v1", name: "宝可梦", number: "v1", setID: "s", setName: "Set", official: 165, printed: "7/165")
        let v2 = Card(id: "zh-tw/v2", name: "宝可梦", number: "v2", setID: "s", setName: "Set", official: 165, printed: "8/165")
        var run = Run()
        let both = frame([(v1, 0.95), (v2, 0.90)], read: ["7/165", "8/165"], sharing: [v1, v2], script: .chinese)
        let mine = frame([(v1, 0.95), (v2, 0.90)], read: ["7/165"], sharing: [v1, v2], script: .chinese)
        #expect(run.events(both) == [])
        let events = run.feed(mine, times: 40)
        #expect(events.map(\.0) == [1, 3])
        #expect(events.map(\.1) == [.choose([v1, v2]), .accept(v1, how: .number)])
        // Only once while the card stays.
        #expect(run.events(mine, times: 40) == [])
    }
}


/// The second review of pull request 77: the next card after the first, and when the app asks.
struct AfterTheFirstCard {
    private func v(_ id: String, _ printed: String, _ lang: String = "zh-cn", set: String = "s", official: Int = 165) -> Card {
        Card(id: "\(lang)/\(id)", name: "宝可梦", number: id, setID: set, setName: "Set", official: official, printed: printed)
    }

    /// Another version held up right after the first meets the same rule as the first and is accepted, not ignored.
    @Test func anotherVersionHeldUpRightAfterIsAccepted() {
        let v1 = v("v1", "7/165"), v2 = v("v2", "8/165")
        let one = frame([(v1, 0.95), (v2, 0.90)], read: ["7/165"], sharing: [v1, v2], script: .simplified)
        let two = frame([(v2, 0.95), (v1, 0.90)], read: ["8/165"], sharing: [v1, v2], script: .simplified)
        var run = Run()
        #expect(run.events(one, times: 5) == [.accept(v1, how: .number)])
        let events = run.feed(two, times: 60)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.accept(v2, how: .number)])
    }

    /// When the number and the picture don't agree, the next version is asked about instead, and not again.
    @Test func anotherVersionIsAskedAboutWhenTheRuleSaysAsk() {
        let v1 = v("v1", "7/165"), v2 = v("v2", "8/165")
        let one = frame([(v1, 0.95), (v2, 0.90)], read: ["7/165"], sharing: [v1, v2], script: .simplified)
        let two = frame([(v2, 0.95), (v1, 0.94)], read: ["8/165"], sharing: [v1, v2], script: .simplified)
        var run = Run()
        _ = run.events(one, times: 5)
        let events = run.feed(two, times: 60)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.choose([v2, v1])])
        #expect(run.events(two, times: 60) == [])
    }

    /// While nothing says another card is in view, the accepted card stays quiet: no number read, or one misread frame.
    @Test func quietWhileNothingSaysAnotherCardIsInView() {
        let v1 = v("v1", "7/165"), v2 = v("v2", "8/165")
        let one = frame([(v1, 0.95), (v2, 0.90)], read: ["7/165"], sharing: [v1, v2], script: .simplified)
        var run = Run()
        _ = run.events(one, times: 5)
        let unread = frame([(v1, 0.95), (v2, 0.90)], sharing: [v1, v2], script: .simplified)
        #expect(run.events(unread, times: 20) == [])
        // One misread frame naming the other version neither accepts it nor asks again; the picture is against it.
        let misread = frame([(v1, 0.95), (v2, 0.90)], read: ["8/165"], sharing: [v1, v2], script: .simplified)
        #expect(run.events(misread, times: 3) == [])
    }

    /// A picked card is not replaced by one misread frame, and the question does not come back after the pick.
    @Test func noSecondQuestionAfterAPick() {
        let vs = [v("v1", "101/9", official: 9), v("v2", "102/9", official: 9), v("v3", "111/9", official: 9)]
        func f(_ n: String, _ like: [(Card, Float)]) -> FrameResult {
            frame(like, read: [n], script: .simplified, byNumber: vs.filter { $0.printed == n }.map { ($0, 0.80) }, gemPack: [n])
        }
        var run = Run(setSizes: [9])
        let like: [(Card, Float)] = [(vs[0], 0.95), (vs[1], 0.945)]
        #expect(run.feed(f("101/9", like), times: 5).map(\.1) == [.choose([vs[0], vs[1]])])
        run.tracker.picked(vs[0])
        // A misread digit brings another card among the choices: no new question, no accept.
        #expect(run.events(f("111/9", like), times: 10) == [])
        #expect(run.events(f("101/9", like), times: 10) == [])
    }

    /// A rival's number read in one frame is not forgotten by a blank frame between.
    @Test func aRivalsNumberIsNotForgottenByABlankFrame() {
        let v1 = v("v1", "7/165", "zh-tw"), v2 = v("v2", "8/165", "zh-tw")
        func f(_ read: [String]) -> FrameResult { frame([(v1, 0.95), (v2, 0.90)], read: read, sharing: [v1, v2], script: .chinese) }
        var run = Run()
        _ = run.events(f(["8/165"]))
        _ = run.events(f([]))
        let events = run.feed(f(["7/165"]), times: 3)
        #expect(events.map(\.1) == [.choose([v1, v2])])
    }

    /// A four-digit number misread in two digits is not accepted at once: the best match counts as a rival.
    @Test func aFourDigitNumberMisreadInTwoDigitsDoesNotAcceptAtOnce() {
        let truth = v("t", "2307/7", set: "CBB4C", official: 7), other = v("o", "2101/7", set: "CBB6C", official: 7)
        let r = frame([(truth, 0.90)], read: ["2101/7", "2101"], script: .simplified,
                      byNumber: [(other, 0.72)], gemPack: ["2101/7", "2101"])
        var run = Run(setSizes: [7])
        let events = run.feed(r, times: 3)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.choose([other, truth])])
    }

    /// The question includes the best match, not only the card the misread number named.
    @Test func theQuestionIncludesTheBestMatch() {
        let truth = v("t", "2307/7", set: "CBB4C", official: 7), other = v("o", "2101/7", set: "CBB6C", official: 7)
        let rival = v("rv", "2102/7", set: "CBB4C", official: 7)
        let r = frame([(truth, 0.90), (rival, 0.89)], read: ["2101/7", "2101"], script: .simplified,
                      byNumber: [(other, 0.72)], gemPack: ["2101/7", "2101"])
        var run = Run(setSizes: [7])
        let events = run.feed(r, times: 3)
        #expect(events.map(\.1) == [.choose([other, truth, rival])])
    }

    /// Two packs share one number: all of them are among the choices, the most alike first.
    @Test func allCardsWithTheReadNumberAreChosenMostAlikeFirst() {
        let top = v("t", "1/165"), wrongPack = v("p4", "2607/7", set: "CBB4C", official: 7), right = v("p6", "2607/7", set: "CBB6C", official: 7)
        let r = frame([(top, 0.88)], read: ["2607/7", "2607"], byNumber: [(wrongPack, 0.70), (right, 0.86)], gemPack: ["2607/7", "2607"])
        var run = Run(setSizes: [7, 165])
        let events = run.feed(r, times: 40)
        #expect(events.map(\.1) == [.choose([right, wrongPack, top])])
    }

    /// A number read early and then lost still ends in a question, with the read card first.
    @Test func aNumberReadEarlyAndThenLostStillAsks() {
        let cards = (1...5).map { card("c\($0)", printed: "\($0)/165", language: "zh-cn") }
        let like = cards.enumerated().map { ($0.element, 0.95 - 0.01 * Float($0.offset)) }
        var run = Run()
        _ = run.events(frame(like, read: ["4/165"], script: .simplified, lookedUp: [(cards[3], 0.92)]), times: 4)
        let events = run.feed(frame(like, script: .simplified), times: 60)
        #expect(events.map(\.0) == [8])
        #expect(events.map(\.1) == [.choose([cards[3], cards[0], cards[1], cards[2], cards[4]])])
        #expect(run.events(frame(like, script: .simplified), times: 60) == [])
    }

    /// A number that lost its first digit asks nothing, also when the lookup found the shorter number's card.
    @Test func aNumberThatLostItsFirstDigitAsksNothing() {
        let long = card("l", printed: "114/130"), short = card("s", printed: "14/130")
        var run = Run(setSizes: [130])
        let r = frame([(long, 0.9), (short, 0.6)], read: ["14/130"], script: .latin, lookedUp: [(short, 0.85)])
        #expect(run.events(r, times: 40) == [])
    }

    /// A number from a set that isn't there gives the message, though its digits before the line are also a bare
    /// Gem Pack number; read with four digits before the line, the digits after it say nothing.
    @Test func aNumberFromASetThatIsNotThereGivesTheMessage() {
        var run = Run()
        _ = run.events(frame([(a, 0.9), (b, 0.6)], read: ["103/77"], script: .latin), times: 2)
        #expect(run.tracker.unknownNumber(setSizes: [198]) == "103/77")
        run = Run()
        _ = run.events(frame([(a, 0.9), (b, 0.6)], read: ["103/77", "103"], script: .latin, gemPack: ["103/77", "103"]), times: 2)
        #expect(run.tracker.unknownNumber(setSizes: [198]) == nil)
    }

    /// The frame count of the previous card does not carry over: the next card is judged by its own frames.
    @Test func theFrameCountDoesNotCarryOverToTheNextCard() {
        let x = v("x", "50/165"), v1 = v("v1", "7/165"), v2 = v("v2", "8/165")
        var run = Run()
        _ = run.events(frame([(x, 0.95)], script: .chinese), times: 11)
        let events = run.feed(frame([(v1, 0.95), (v2, 0.90)], read: ["7/165"], sharing: [v1, v2], script: .simplified), times: 5)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.accept(v1, how: .number)])
    }

    /// A question does not come back every twelve frames while the same card stays, also not after a dismissal.
    @Test func aQuestionComesOnceWhileTheCardStays() {
        let j = card("j", printed: "9/98", language: "ja")
        let cards = (1...5).map { card("c\($0)", printed: "\($0)/165", language: "zh-cn") }
        let like = cards.enumerated().map { ($0.element, 0.95 - 0.01 * Float($0.offset)) }
        var run = Run()
        #expect(run.events(frame([(j, 0.95)], read: ["9/98"], script: .japanese), times: 2) == [.accept(j, how: .number)])
        let events = run.feed(frame(like, read: ["4/165"], script: .simplified, lookedUp: [(cards[3], 0.92)]), times: 60)
        #expect(events.map(\.0) == [12])
        #expect(events.map(\.1) == [.choose([cards[3], cards[0], cards[1], cards[2], cards[4]])])
        // Dismissed, the same card in view is not asked about again.
        #expect(run.events(frame(like, read: ["4/165"], script: .simplified, lookedUp: [(cards[3], 0.92)]), times: 60) == [])
    }

    /// A misread digit after a pick neither asks again nor accepts, also when the misread number names a card
    /// among the picture ties, and also when the best match fluctuates between cards with the same artwork.
    /// A version really held up right after is still accepted.
    @Test func aMisreadDigitAfterAPickDoesNotAskAgain() {
        let t = v("t", "2805/7", set: "CBB4C", official: 7), f = v("f", "2804/7", set: "CBB4C", official: 7)
        let n = v("n", "2803/7", set: "CBB4C", official: 7)
        func gem(_ like: [(Card, Float)], _ read: String, _ found: Card) -> FrameResult {
            let bare = String(read.split(separator: "/").first!)
            return frame(like, read: [read, bare], script: .simplified, byNumber: [(found, 0.90)], gemPack: [read, bare])
        }
        var run = Run(setSizes: [7])
        // The first card is asked about, because the number and the picture don't agree well enough to accept,
        // and then picked.
        #expect(run.feed(gem([(t, 0.95), (f, 0.94)], "2805/7", t), times: 5).map(\.1) == [.choose([t, f])])
        run.tracker.picked(t)
        // A misread digit naming a neighbour among the ties: no new question, no accept.
        #expect(run.events(gem([(t, 0.95), (f, 0.94), (n, 0.93)], "2803/7", n), times: 3) == [])
        // The best match fluctuating to another card with the same artwork says nothing either.
        #expect(run.events(gem([(f, 0.95), (t, 0.94), (n, 0.93)], "2803/7", n), times: 3) == [])
        // A version really held up right after, its number naming the best match, is still accepted.
        #expect(run.feed(gem([(f, 0.95), (t, 0.90)], "2804/7", f), times: 5).map(\.1) == [.accept(f, how: .number)])
    }

    /// A misread number after a card was chosen by hand does not replace it, not even when the misread names a
    /// card with no shared artwork, which no rival holds back. Another card really in view still replaces it.
    @Test func aMisreadNumberAfterAPickDoesNotReplaceIt() {
        let t = v("t", "2805/7", set: "CBB4C", official: 7), x = v("x", "9/165", official: 165)
        var run = Run(setSizes: [7, 165])
        let bare = "2805"
        let first = frame([(t, 0.95)], read: ["2805/7", bare], script: .simplified, byNumber: [(t, 0.93)], gemPack: ["2805/7", bare])
        #expect(run.events(first) == [.accept(t, how: .number)])
        run.tracker.picked(t)
        // One misread frame naming an unrelated card: no accept, no question.
        let misread = frame([(t, 0.95), (x, 0.80)], read: ["9/165"], script: .simplified)
        #expect(run.events(misread, times: 3) == [])
        // Another card really in view, the number naming the best match, is accepted.
        let heldUp = frame([(x, 0.95), (t, 0.60)], read: ["9/165"], script: .simplified)
        #expect(run.feed(heldUp, times: 3).map(\.1) == [.accept(x, how: .number)])
    }
}

/// The third review of pull request 77: a number read clearly, frame after frame, says that another card is
/// in view, also when the picture is the same (a reprint), in English and Japanese too. The quiet rule keeps
/// holding for a number one character from a reported card's and for four-digit Gem Pack numbers.
struct ANumberReadClearly {
    /// Two reprints of one card: the same picture in another set, numbers that differ in more than one character.
    private func v(_ id: String, _ printed: String, _ lang: String = "en", set: String) -> Card {
        Card(id: "\(lang)/\(id)", name: "Pebblit", number: id, setID: set, setName: "Set", official: 165, printed: printed)
    }

    /// Case a: the first frame misreads the number as the reprint's and the reprint is a little more alike, so
    /// the wrong card is accepted, as on main. The right number is then read frame after frame, and the app
    /// corrects itself instead of keeping the wrong card and its price.
    @Test func aWrongCardFromTheFirstFrameIsCorrectedByTheRightNumber() {
        let right = v("r", "4/102", set: "s1"), reprint = v("p", "63/110", set: "s2")
        let misread = frame([(reprint, 0.94), (right, 0.93)], read: ["63/110"], sharing: [right, reprint], script: .latin)
        var run = Run()
        #expect(run.events(misread) == [.accept(reprint, how: .number)])
        let rightFrames = frame([(reprint, 0.94), (right, 0.93)], read: ["4/102"], sharing: [right, reprint], script: .latin)
        let events = run.feed(rightFrames, times: 40)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.accept(right, how: .number)])
    }

    /// Case b: the number can't be read, the app asks, the user closes the question and holds the card better.
    /// The number is then read clearly, and the card is recognised instead of the app staying silent.
    @Test func aQuestionPutAsideIsAnsweredWhenTheNumberBecomesReadable() {
        let card = v("r", "4/102", set: "s1"), reprint = v("p", "63/110", set: "s2")
        let hidden = frame([(card, 0.94), (reprint, 0.93)], sharing: [card, reprint], script: .latin)
        var run = Run()
        #expect(run.events(hidden, times: 13) == [.choose([card, reprint])])
        #expect(run.events(hidden, times: 20) == [])
        let readable = frame([(card, 0.94), (reprint, 0.93)], read: ["4/102"], sharing: [card, reprint], script: .latin)
        let events = run.feed(readable, times: 40)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.accept(card, how: .number)])
    }

    /// Case c: the next card is a reprint of the one before, held up right after with no gap, and the first is
    /// still a little more alike. Its number, read clearly, is accepted.
    @Test func aReprintHeldUpRightAfterIsAcceptedByItsNumber() {
        let first = v("r", "4/102", set: "s1"), reprint = v("p", "63/110", set: "s2")
        var run = Run()
        let one = frame([(first, 0.94), (reprint, 0.93)], read: ["4/102"], sharing: [first, reprint], script: .latin)
        #expect(run.events(one, times: 3) == [.accept(first, how: .number)])
        let two = frame([(first, 0.94), (reprint, 0.93)], read: ["63/110"], sharing: [first, reprint], script: .latin)
        let events = run.feed(two, times: 40)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.accept(reprint, how: .number)])
    }

    /// Case d: a question with the number hidden, one card picked, then the other one held up with its number
    /// read. Also when the pick was wrong, the card now in view is recognised.
    @Test func aCardPickedInAQuestionDoesNotHideTheOtherOne() {
        let picked = v("r", "4/102", set: "s1"), other = v("p", "63/110", set: "s2")
        let hidden = frame([(picked, 0.94), (other, 0.93)], sharing: [picked, other], script: .latin)
        var run = Run()
        #expect(run.events(hidden, times: 13) == [.choose([picked, other])])
        run.tracker.picked(picked)
        let two = frame([(picked, 0.94), (other, 0.93)], read: ["63/110"], sharing: [picked, other], script: .latin)
        let events = run.feed(two, times: 40)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.accept(other, how: .number)])
        // The pick was wrong: the other one is still recognised when it is held up.
        var wrong = Run()
        _ = wrong.events(hidden, times: 13)
        wrong.tracker.picked(other)
        let back = frame([(picked, 0.94), (other, 0.93)], read: ["4/102"], sharing: [picked, other], script: .latin)
        #expect(wrong.feed(back, times: 40).map(\.1) == [.accept(picked, how: .number)])
    }

    /// One misread frame still changes nothing: it neither accepts the other card nor asks again, and the
    /// reported card's own number read again says nothing new either.
    @Test func oneMisreadFrameStillChangesNothing() {
        let first = v("r", "4/102", set: "s1"), reprint = v("p", "63/110", set: "s2")
        var run = Run()
        let one = frame([(first, 0.94), (reprint, 0.93)], read: ["4/102"], sharing: [first, reprint], script: .latin)
        #expect(run.events(one, times: 3) == [.accept(first, how: .number)])
        let misread = frame([(first, 0.94), (reprint, 0.93)], read: ["63/110"], sharing: [first, reprint], script: .latin)
        #expect(run.events(misread) == [])
        #expect(run.events(one, times: 10) == [])
    }

    /// The quiet rule keeps holding for a number one character from the reported card's, also when it is read
    /// clearly frame after frame: a misread digit must never decide between cards with the same picture.
    @Test func aNumberOneCharacterFromTheReportedCardStaysQuiet() {
        let first = v("r", "7/165", set: "s1"), neighbour = v("n", "8/165", set: "s2")
        var run = Run()
        let one = frame([(first, 0.94), (neighbour, 0.93)], read: ["7/165"], sharing: [first, neighbour], script: .latin)
        #expect(run.events(one, times: 3) == [.accept(first, how: .number)])
        let two = frame([(first, 0.94), (neighbour, 0.93)], read: ["8/165"], sharing: [first, neighbour], script: .latin)
        #expect(run.events(two, times: 40) == [])
    }

    /// The same for a number read with four digits before the line (Gem Packs): read clearly frame after
    /// frame, two digits off the picked card's, it still neither accepts another pack's card nor asks again.
    @Test func aFourDigitNumberReadClearlyAfterAPickStaysQuiet() {
        let picked = v("t", "2805/7", "zh-cn", set: "CBB4C"), other = v("o", "2101/7", "zh-cn", set: "CBB6C")
        func gem(_ read: String, _ found: Card) -> FrameResult {
            let bare = String(read.split(separator: "/").first!)
            return frame([(picked, 0.95), (other, 0.94)], read: [read, bare], sharing: [picked, other], script: .simplified,
                         byNumber: [(found, 0.90)], gemPack: [read, bare])
        }
        var run = Run(setSizes: [7])
        #expect(run.events(gem("2805/7", picked), times: 3) == [.accept(picked, how: .number)])
        run.tracker.picked(picked)
        #expect(run.events(gem("2101/7", other), times: 40) == [])
    }

    /// A question is forgotten when the card has been away: back after five frames without a card, it may be
    /// asked about again.
    @Test func aQuestionIsForgottenWhenTheCardHasBeenAway() {
        let card = v("r", "4/102", set: "s1"), reprint = v("p", "63/110", set: "s2")
        let hidden = frame([(card, 0.94), (reprint, 0.93)], sharing: [card, reprint], script: .latin)
        var run = Run()
        #expect(run.events(hidden, times: 13) == [.choose([card, reprint])])
        #expect(run.events(hidden, times: 20) == [])
        _ = run.events(empty, times: 5)
        #expect(run.events(hidden, times: 13) == [.choose([card, reprint])])
    }

    /// Another card is accepted when the best match has clearly changed: no reported card is among the ties,
    /// so the number read names a card nobody was given, at once, not only after two frames.
    @Test func anotherCardIsAcceptedWhenTheBestMatchHasClearlyChanged() {
        let first = v("r", "4/102", set: "s1"), held = v("h", "9/98", set: "s2"), reprint = v("p", "10/98", set: "s3")
        var run = Run()
        let one = frame([(first, 0.94)], read: ["4/102"], script: .latin)
        #expect(run.events(one, times: 3) == [.accept(first, how: .number)])
        let two = frame([(reprint, 0.94), (held, 0.93), (first, 0.60)], read: ["9/98"], sharing: [held, reprint], script: .latin)
        let events = run.feed(two, times: 3)
        #expect(events.map(\.0) == [1])
        #expect(events.map(\.1) == [.accept(held, how: .number)])
    }
}

/// Rules from the reviews of pull request 77 that no test failed when turned off. Each test here fails
/// while its rule is off, so the rule is guarded now.
struct PreviouslyUnguardedRules {
    /// The rivals are asked about at the twelfth frame though the number was read only once: the card has
    /// been in view for chooseFrames frames.
    @Test func rivalQuestionAtTheTwelfthFrameThoughTheNumberWasReadOnce() {
        let v1 = Card(id: "zh-tw/v1", name: "宝可梦", number: "v1", setID: "s", setName: "Set", official: 165, printed: "7/165")
        let v2 = Card(id: "zh-tw/v2", name: "宝可梦", number: "v2", setID: "s", setName: "Set", official: 165, printed: "8/165")
        var run = Run()
        // Eleven frames with the card in view, the number not read, nothing decided.
        let waiting = frame([(v1, 0.66), (v2, 0.65)], sharing: [v1, v2], script: .chinese)
        #expect(run.events(waiting, times: 11) == [])
        // The twelfth frame reads the number once: not often enough to decide by itself, but the card has
        // been in view long enough, so the versions are asked about.
        let read = frame([(v1, 0.66), (v2, 0.65)], read: ["7/165"], sharing: [v1, v2], script: .chinese)
        let events = run.feed(read)
        #expect(events.map(\.1) == [.choose([v1, v2])])
        // The question came after twelve frames of the attempt, not after the number was read twice.
        #expect(run.tracker.lastAttempt.frames == 12)
    }

    /// A number read with four digits before the line makes any card with the same picture a rival, also one
    /// in another set: no accept at once, the number must be read twice first.
    @Test func aGemPackRivalInAnotherSetStillBlocksTheAtOnceAccept() {
        let g = Card(id: "zh-cn/g", name: "宝可梦", number: "g", setID: "CBB4C", setName: "Set", official: 7, printed: "2607/7")
        let r = Card(id: "zh-cn/r", name: "宝可梦", number: "r", setID: "CBB6C", setName: "Set", official: 7, printed: "2607/8")
        var run = Run(setSizes: [7])
        let f = frame([(g, 0.90), (r, 0.85)], read: ["2607/7", "2607"], sharing: [g, r], script: .simplified, gemPack: ["2607/7", "2607"])
        let events = run.feed(f, times: 2)
        #expect(events.map(\.0) == [2])
        #expect(events.map(\.1) == [.accept(g, how: .number)])
    }

    /// Rivals that are not Gem Pack rivals must be versions of one card, in the same set: the same picture,
    /// name and easily mixed up numbers in another set is not a rival, and the read number accepts at once.
    @Test func aVersionInAnotherSetIsNotARival() {
        let v1 = Card(id: "zh-tw/v1", name: "宝可梦", number: "v1", setID: "s1", setName: "Set", official: 165, printed: "7/165")
        let v2 = Card(id: "zh-tw/v2", name: "宝可梦", number: "v2", setID: "s2", setName: "Set", official: 165, printed: "8/165")
        var run = Run()
        let f = frame([(v1, 0.95), (v2, 0.90)], read: ["7/165"], sharing: [v1, v2], script: .chinese)
        let events = run.feed(f, times: 2)
        #expect(events.map(\.0) == [1])
        #expect(events.map(\.1) == [.accept(v1, how: .number)])
    }

    /// When the number read twice is from a set that isn't there, the message about the set is shown instead
    /// of a question, though the lookup found a card with that number.
    @Test func aReadNumberFromASetThatIsNotThereGivesTheMessageNotAQuestion() {
        let a = card("a", printed: "1/198"), b = card("b", printed: "2/198"), x = card("x", printed: "5/198")
        let there = card("t", printed: "9/77")
        var run = Run()  // set sizes 98, 24, 165, 198: 77 is not among them
        let f = frame([(a, 0.9), (b, 0.6)], read: ["9/77"], sharing: [a, x], lookedUp: [(there, 0.85)])
        #expect(run.events(f, times: 15) == [])
        #expect(run.tracker.unknownNumber(setSizes: run.setSizes) == "9/77")
    }

    /// While a card that isn't there was seen, a number read twice that isn't the card's own gives no
    /// question either: what was said about the card that isn't there stands.
    @Test func noDeadEndQuestionWhileACardThatIsNotThereWasSeen() {
        let known = card("k", printed: "24/98", language: "zh-tw")
        let a = card("a", printed: "1/198"), b = card("b", printed: "2/198"), x = card("x", printed: "5/198")
        let there = card("t", printed: "9/198")
        var run = Run()
        // A card that isn't there, written with something no card like it is: remembered, with its picture.
        var foreign = FrameResult()
        foreign.foreign = true
        foreign.script = .japanese
        foreign.printed = ["24/98"]
        foreign.candidates = [Candidate(card: known, similarity: 0.9)]
        foreign.samePicture = [Candidate(card: known, similarity: 0.9)]
        #expect(run.events(foreign, times: 2) == [])
        #expect(run.tracker.foreign == .japanese && run.tracker.samePicture == [known])
        // Then a card whose number is read twice and is not its own: no question while that message stands.
        let f = frame([(a, 0.65), (b, 0.64)], read: ["9/198"], sharing: [a, x], lookedUp: [(there, 0.60)])
        #expect(run.events(f, times: 15) == [])
    }

    /// The twin is only computed when the text says Chinese without the kind or couldn't be read: when it
    /// says traditional, a twin in the other kind does not hold the number back.
    @Test func theTextSaysTheKindSoATwinDoesNotHoldTheNumberBack() {
        let tw = card("x", printed: "7/165", language: "zh-tw"), cn = card("x", printed: "7/165", language: "zh-cn")
        var run = Run()
        let r = frame([(tw, 0.95)], read: ["7/165"], script: .traditional, twin: { card in card.id == tw.id ? (cn, 0.94) : nil })
        #expect(r.confirmed == tw)
        #expect(run.events(r, times: 30) == [.accept(tw, how: .number)])
    }

    /// The lost-first-digit filter applies to looked-up cards too: "14/130" read on a card printed "114/130"
    /// is not the shorter number's card, though the lookup found it. A number that is no suffix is used.
    @Test func aLookedUpNumberThatLostItsFirstDigitIsNotAmongTheReadCards() {
        let long = card("l", printed: "114/130", language: "zh-cn"), short = card("s", printed: "14/130", language: "zh-cn")
        let other = card("o", printed: "9/130", language: "zh-cn")
        let r = frame([(long, 0.9)], read: ["14/130", "9/130"], lookedUp: [(short, 0.85), (other, 0.80)])
        #expect(r.readCards.map(\.card) == [other])
    }

    /// The twin is compared with the read card's own likeness, not the top match's: the card whose number was
    /// read is not among the picture matches, and its own similarity is what the twin is measured against.
    @Test func theTwinIsComparedWithTheReadCardsOwnLikeness() {
        let top = card("t", printed: "114/165", language: "zh-tw")
        let read = card("r", printed: "7/165", language: "zh-tw")
        let looked = card("c", printed: "14/165", language: "zh-tw")
        let cn = card("n", printed: "7/165", language: "zh-cn")
        // "14/165" read on a card printed "114/165" has lost its first digit, so the card the lookup found is
        // confirmed by the number but is not the card whose number was read. That is the same-picture card,
        // whose own likeness (0.76) the twin (0.70) is compared with, not the top match's (0.95).
        let r = frame([(top, 0.95)], read: ["14/165", "7/165"], sharing: [top, read], script: .chinese,
                      byNumber: [(looked, 0.80)],
                      twin: { card in card.id == read.id ? (cn, 0.70) : nil },
                      likeness: { card in card.id == read.id ? 0.76 : nil })
        #expect(r.confirmed == nil)
        #expect(r.severalLanguages)
        #expect(r.sharing.contains(cn))
    }

    /// The same when only the language of the card that isn't there was named, without its picture: the
    /// `foreign == nil` half of the dead-end guard on its own.
    @Test func noDeadEndQuestionWhileOnlyTheForeignLanguageWasNamed() {
        let known = card("k", printed: "24/98", language: "zh-tw")
        let a = card("a", printed: "1/198"), b = card("b", printed: "2/198"), x = card("x", printed: "5/198")
        let there = card("t", printed: "9/198")
        var run = Run()
        var foreign = FrameResult()
        foreign.foreign = true
        foreign.script = .japanese
        foreign.printed = ["24/98"]
        foreign.candidates = [Candidate(card: known, similarity: 0.9)]
        #expect(run.events(foreign, times: 2) == [])
        #expect(run.tracker.foreign == .japanese && run.tracker.samePicture.isEmpty)
        let f = frame([(a, 0.65), (b, 0.64)], read: ["9/198"], sharing: [a, x], lookedUp: [(there, 0.60)])
        #expect(run.events(f, times: 15) == [])
    }
}
