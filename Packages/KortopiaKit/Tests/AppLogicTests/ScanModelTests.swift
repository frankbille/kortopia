import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee")

private func accept(_ card: Card, how: ScanTracker.Match = .number) -> ScanUpdate {
    ScanUpdate(event: .accept(card, how: how), present: true, stamp: "1")
}
private let another = ScanUpdate(present: true, other: true), same = ScanUpdate(present: true), nothing = ScanUpdate()

private extension ScanModel {
    var result: ScanResult? { if case .found(let result) = state { result } else { nil } }
    func receive(_ update: ScanUpdate, times: Int) { for _ in 0..<times { receive(update) } }
}

struct ScanStates {
    let model = ScanModel(portfolio: portfolio())

    @Test func lookingAndBack() {
        #expect(model.state == .idle)
        model.receive(another)
        #expect(model.state == .looking)
        model.receive(nothing, times: 4)
        #expect(model.state == .looking)
        model.receive(nothing)
        #expect(model.state == .idle)
    }

    @Test func everyCardAndTheChoicesAreAnOfferOfTheirOwn() throws {
        #expect(model.offer == nil)
        model.receive(accept(pineco))
        let first = try #require(model.offer)
        model.receive(same)
        #expect(model.offer == first)
        model.receive(accept(eevee))
        #expect(model.offer != nil && model.offer != first)
        model.discard()
        #expect(model.offer == nil)
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        #expect(model.offer == .choices)
    }

    @Test func unknownSet() {
        model.receive(ScanUpdate(present: true, other: true, unknownNumber: "12/86"))
        #expect(model.state == .unknownSet("12/86", coming: false))
    }

    @Test func found() {
        model.receive(accept(pineco, how: .numberOnly))
        #expect(model.result?.card == pineco)
        #expect(model.result?.version == "normal")
        #expect(model.result?.numberOnly == true)
        #expect(model.foundCount == 1)
    }

    @Test func aCardWithoutVersions() {
        model.receive(accept(card(versions: [])))
        #expect(model.result?.version == "")
    }

    @Test func staysWhenTheCardIsGoneOrStillThere() {
        model.receive(accept(pineco))
        model.receive(same, times: 3)
        model.receive(nothing, times: 30)
        #expect(model.result?.card == pineco)
    }

    @Test func goesWhenAnotherCardIsHeldUpTwice() {
        model.receive(accept(pineco))
        model.receive(another)
        model.receive(same)
        model.receive(another)
        #expect(model.result != nil)
        model.receive(another)
        #expect(model.state == .looking)
        #expect(!model.add())
    }

    @Test func recoversWhenFramesAreRecognisedAgain() {
        model.receive(ScanUpdate(failure: "no graphics"))
        model.receive(ScanUpdate())
        #expect(model.state == .idle)
        model.receive(ScanUpdate(present: true))
        #expect(model.state == .looking)
    }

    @Test func failure() {
        model.receive(ScanUpdate(failure: "no cards"))
        #expect(model.state == .failed("no cards"))
    }
}

struct ScanChoosing {
    /// What the recogniser was told.
    private final class Answers { var all: [Card?] = [] }

    private let owned = portfolio()
    private let log = ScanLog(directory: .temporaryDirectory.appending(path: UUID().uuidString))
    private let answers = Answers()
    private let model: ScanModel
    private let choose = ScanUpdate(event: .choose([pineco, eevee]), present: true, stamp: "2")

    init() {
        model = ScanModel(portfolio: owned, log: log, answered: { [answers] in answers.all.append($0) }, now: stepping())
        model.receive(choose)
    }

    private var logged: [String] {
        log.flush()
        let text = (try? String(contentsOf: log.directory.appending(path: "log.jsonl"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    @Test func previewingChoosesNothing() {
        model.preview(eevee)
        #expect(model.previewed == eevee)
        #expect(answers.all.isEmpty)
        #expect(logged.isEmpty)
        #expect(model.recent.isEmpty)
        #expect(owned.entries.isEmpty)
        #expect(model.foundCount == 0)
        model.closePreview()
        #expect(model.previewed == nil)
        #expect(model.state == .choose([pineco, eevee]))
        model.preview(pineco)
        #expect(model.previewed == pineco)
    }

    @Test func onlyAnOfferedCardCanBePreviewed() {
        model.preview(card("sv01-002", name: "Heracross"))
        #expect(model.previewed == nil)
    }

    @Test func nothingTheCameraSeesChangesTheChoices() {
        model.preview(eevee)
        model.receive(another, times: 5)
        model.receive(nothing, times: 30)
        model.receive(accept(card("sv01-002")))
        model.receive(ScanUpdate(event: .choose([eevee]), present: true))
        model.receive(ScanUpdate(failure: "no graphics"))
        #expect(model.state == .choose([pineco, eevee]))
        #expect(model.previewed == eevee)
        #expect(model.foundCount == 0)
    }

    @Test func addingChooses() {
        model.preview(eevee)
        #expect(model.addPreviewed(version: "reverse"))
        #expect(model.previewed == nil)
        #expect(answers.all == [eevee])
        #expect(logged.count == 2)
        #expect(logged.first?.contains("confirmed") == true && logged.last?.contains("picked") == true)
        #expect(owned.owned(eevee.id) == ["reverse": 1])
        #expect(model.result?.card == eevee)
        #expect(model.result?.version == "reverse")
        #expect(model.result?.addedCount == 1)
        #expect(model.recent.map(\.card) == [eevee])
        #expect(model.recent.first?.version == "reverse")
        #expect(model.chosenCount == 1)
        #expect(model.foundCount == 0)
        model.undo()
        #expect(owned.entries.isEmpty)
    }

    @Test func theNextCardTakesTheAddedOneAway() {
        model.preview(eevee)
        model.addPreviewed(version: "normal")
        model.receive(another, times: 2)
        #expect(model.state == .looking)
        #expect(!model.add())
        model.receive(accept(pineco))
        #expect(model.result?.card == pineco)
        #expect(model.result?.addedCount == 0)
    }

    @Test func addingTwiceInARowSavesOneCopy() {
        model.preview(eevee)
        #expect(model.addPreviewed(version: "normal"))
        #expect(!model.addPreviewed(version: "normal"))
        #expect(owned.owned(eevee.id) == ["normal": 1])
        #expect(answers.all.count == 1)
    }

    @Test func aFailedSaveKeepsThePreview() {
        var told = false
        let model = ScanModel(portfolio: Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged }, log: log) { _ in told = true }
        model.receive(choose)
        model.preview(eevee)
        #expect(!model.addPreviewed(version: "normal"))
        #expect(model.previewed == eevee)
        #expect(model.state == .choose([pineco, eevee]))
        #expect(!told)
        #expect(logged.isEmpty)
        #expect(model.recent.isEmpty)
        #expect(model.chosenCount == 0)
    }

    @Test func leaving() {
        model.preview(eevee)
        model.leaveChoices()
        #expect(model.state == .idle)
        #expect(model.previewed == nil)
        #expect(answers.all == [nil])
        #expect(logged.isEmpty)
        #expect(model.recent.isEmpty)
        #expect(owned.entries.isEmpty)
        model.leaveChoices()
        #expect(answers.all.count == 1)
        model.receive(same, times: 30)
        #expect(model.state == .idle)
        model.receive(accept(pineco))
        #expect(model.result?.card == pineco)
    }

    @Test func previewingLoadsThePrice() throws {
        let owned = portfolio(catalog: try catalog(prices: [eevee.id: [euro(2)]]))
        let model = ScanModel(portfolio: owned)
        model.receive(choose)
        #expect(owned.prices[eevee.id] == nil)
        model.preview(eevee)
        #expect(owned.prices[eevee.id]?.prices == [euro(2)])
    }
}

/// The larger view of a card that was found.
struct ScanCloserLook {
    /// What the recogniser was told.
    private final class Answers { var all: [Card?] = [] }

    private let owned = portfolio()
    private let log = ScanLog(directory: .temporaryDirectory.appending(path: UUID().uuidString))
    private let answers = Answers()
    private let model: ScanModel

    init() {
        model = ScanModel(portfolio: owned, log: log, answered: { [answers] in answers.all.append($0) }, now: stepping())
        model.receive(accept(pineco))
    }

    private var logged: [String] {
        log.flush()
        let text = (try? String(contentsOf: log.directory.appending(path: "log.jsonl"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    @Test func closingChangesNothing() {
        model.add()
        let before = model.state
        model.previewFound()
        #expect(model.previewed == pineco)
        #expect(model.state == before)
        model.closePreview()
        #expect(model.previewed == nil)
        #expect(model.state == before)
        #expect(model.recent.count == 1)
        #expect(owned.owned(pineco.id) == ["normal": 1])
        #expect(model.foundCount == 1)
        #expect(model.chosenCount == 0)
        #expect(answers.all.isEmpty)
    }

    @Test func onlyAFoundCard() {
        model.discard()
        model.previewFound()
        #expect(model.previewed == nil)
        model.receive(another)
        model.previewFound()
        #expect(model.previewed == nil)
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        model.previewFound()
        #expect(model.previewed == nil)
    }

    @Test func addingShowsTheResultAsAdded() {
        let scan = model.result?.scan
        model.previewFound()
        #expect(model.addPreviewed(version: "normal"))
        #expect(model.previewed == nil)
        #expect(model.result?.scan == scan)
        #expect(model.result?.addedCount == 1)
        #expect(model.chosenCount == 1)
        #expect(model.foundCount == 1)
        #expect(model.recent.map(\.card) == [pineco])
        // It was found, not chosen among several.
        #expect(answers.all.isEmpty)
        #expect(logged == [#"{"card":"sv01-001","event":"confirmed","frame":"1"}"#])
        #expect(model.undo())
        #expect(owned.entries.isEmpty)
        #expect(model.result?.addedCount == 0)
    }

    @Test func copiesFromBothPlacesAreCountedTogether() {
        model.add()
        model.previewFound()
        model.addPreviewed(version: "normal")
        model.add()
        model.previewFound()
        model.addPreviewed(version: "normal")
        #expect(model.result?.addedCount == 4)
        #expect(model.result?.ownership == Ownership.none)
        #expect(model.recent.map { model.lines($0) } == [[ScanModel.Line(version: "normal", added: 4)]])
        for left in [3, 2, 1, 0] {
            #expect(model.undo())
            #expect(model.result?.addedCount == left)
        }
        #expect(!model.undo())
        #expect(owned.entries.isEmpty)
    }

    @Test func undoLeavesTheCopiesFromBefore() {
        owned.add(pineco, version: "normal")
        model.previewFound()
        model.addPreviewed(version: "normal")
        #expect(model.result?.ownership == .total(2))
        model.undo()
        #expect(!model.undo())
        #expect(model.result?.ownership == .owned(1))
        #expect(owned.owned(pineco.id) == ["normal": 1])
    }

    @Test func theVersionIsTheSameInBothPlaces() {
        model.select(version: "reverse")
        model.previewFound()
        #expect(model.result?.version == "reverse")
        model.select(version: "normal")
        model.closePreview()
        #expect(model.result?.version == "normal")
        #expect(model.recent.first?.version == "normal")
        #expect(model.result?.added == [:])
    }

    @Test func addingAnotherVersion() {
        model.add()
        model.previewFound()
        model.select(version: "reverse")
        #expect(model.addPreviewed(version: "reverse"))
        #expect(model.result?.version == "reverse")
        #expect(model.result?.added == ["normal": 1, "reverse": 1])
        #expect(owned.owned(pineco.id) == ["normal": 1, "reverse": 1])
        model.undo()
        #expect(owned.owned(pineco.id) == ["normal": 1])
        #expect(model.result?.version == "reverse")
    }

    @Test func aDoubleTapSavesOneCopy() {
        let time = Date(timeIntervalSince1970: 0)
        let model = ScanModel(portfolio: owned, now: { time })
        model.receive(accept(pineco))
        model.previewFound()
        #expect(model.addPreviewed(version: "normal"))
        // The second tap lands in the view on its way out, or on the panel.
        #expect(!model.addPreviewed(version: "normal"))
        #expect(!model.add())
        #expect(!model.undo())
        #expect(owned.owned(pineco.id) == ["normal": 1])
    }

    @Test func aFailedSaveKeepsTheView() {
        let owned = Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged }
        let model = ScanModel(portfolio: owned)
        model.receive(accept(pineco))
        model.previewFound()
        let before = model.state
        #expect(!model.addPreviewed(version: "reverse"))
        #expect(owned.saveFailed)
        #expect(model.previewed == pineco)
        #expect(model.state == before)
        #expect(model.chosenCount == 0)
        model.closePreview()
        #expect(model.result?.addedCount == 0)
    }

    @Test func nothingTheCameraSeesReplacesTheCard() {
        // One more would have taken the result away.
        model.receive(another)
        model.previewFound()
        let before = model.state
        model.receive(another, times: 5)
        model.receive(nothing, times: 30)
        model.receive(ScanUpdate(failure: "no graphics"))
        // Refused, so that it is reported again.
        #expect(!model.receive(accept(eevee)))
        #expect(!model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true)))
        #expect(model.previewed == pineco)
        #expect(model.state == before)
        #expect(model.foundCount == 1)
        #expect(model.recent.map(\.card) == [pineco])
        model.closePreview()
        model.receive(another)
        #expect(model.state == before)
    }

    @Test func scanningGoesOnAfterwards() {
        model.previewFound()
        model.closePreview()
        #expect(model.receive(accept(eevee)))
        #expect(model.result?.card == eevee)
        model.previewFound()
        model.addPreviewed(version: "normal")
        #expect(model.receive(another))
        model.receive(another)
        #expect(model.state == .looking)
        #expect(owned.owned(eevee.id) == ["normal": 1])
        #expect(owned.owned(pineco.id) == [:])
    }

    @Test func aCardRemovedFromTheListComesBackWhenItIsAdded() {
        model.removeAll()
        model.previewFound()
        #expect(model.recent.isEmpty)
        model.addPreviewed(version: "reverse")
        #expect(model.recent.map(\.version) == ["reverse"])
        #expect(model.result?.addedCount == 1)
    }

    /// The choices keep the last result in mind, but what is done with them is not about it.
    @Test func aVersionOfAChoiceIsNotThatOfTheCardBefore() {
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        model.preview(eevee)
        model.select(version: "reverse")
        #expect(model.recent.map(\.version) == ["normal"])
    }
}

struct ScanDiscarding {
    /// What the recogniser was told.
    private final class Answers { var all: [Card?] = [] }

    private let owned = portfolio()
    private let log = ScanLog(directory: .temporaryDirectory.appending(path: UUID().uuidString))
    private let answers = Answers()
    private let model: ScanModel

    init() {
        model = ScanModel(portfolio: owned, log: log) { [answers] in answers.all.append($0) }
        model.receive(accept(pineco))
    }

    @Test func leavesWhatWasAddedAndScanned() {
        model.add()
        model.discard()
        #expect(model.state == .idle)
        #expect(owned.owned(pineco.id) == ["normal": 1])
        #expect(model.recent.map(\.card) == [pineco])
        #expect(answers.all.isEmpty)
        // Adding said that it was right. Leaving the card says nothing.
        log.flush()
        let text = try? String(contentsOf: log.directory.appending(path: "log.jsonl"), encoding: .utf8)
        #expect(text?.split(separator: "\n").map(String.init) == [#"{"card":"sv01-001","event":"confirmed","frame":"1"}"#])
    }

    @Test func nothingCanBeAddedOrUndoneAfterwards() {
        model.add()
        model.discard()
        #expect(!model.add())
        model.undo()
        model.select(version: "reverse")
        model.reject()
        model.discard()
        #expect(model.state == .idle)
        #expect(owned.owned(pineco.id) == ["normal": 1])
        #expect(model.recent.map(\.version) == ["normal"])
    }

    @Test func theCardStillInViewIsNotLookedAt() {
        model.discard()
        model.receive(same, times: 30)
        #expect(model.state == .idle)
        // One frame that looks like something else, and the card again.
        model.receive(another)
        model.receive(same, times: 5)
        #expect(model.state == .idle)
        #expect(model.foundCount == 1)
    }

    @Test func theSameCardLaterIsANewResult() {
        model.select(version: "reverse")
        model.add()
        model.discard()
        model.receive(nothing, times: 5)
        model.receive(another)
        #expect(model.state == .looking)
        model.receive(accept(pineco))
        #expect(model.result?.card == pineco)
        #expect(model.result?.addedCount == 0)
        #expect(model.result?.ownedCount == 1)
        #expect(model.result?.version == "normal")
        // What was added stays marked on its own row.
        #expect(model.recent.map(\.version) == ["normal", "reverse"])
        #expect(model.recent.map { model.lines($0).map(\.added) } == [[0], [1]])
        #expect(model.foundCount == 2)
        #expect(!model.undo())
        #expect(owned.owned(pineco.id) == ["reverse": 1])
    }

    @Test func anotherCardIsFoundAtOnce() {
        model.discard()
        model.receive(accept(eevee))
        #expect(model.result?.card == eevee)
        #expect(model.recent.map(\.card) == [eevee, pineco])
        model.discard()
        model.receive(another)
        #expect(model.state == .looking)
        model.receive(ScanUpdate(present: true, other: true, unknownNumber: "12/86"))
        #expect(model.state == .unknownSet("12/86", coming: false))
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        #expect(model.state == .choose([pineco, eevee]))
    }

    @Test func alsoAfterChoosing() {
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        model.preview(eevee)
        model.addPreviewed(version: "normal")
        model.discard()
        model.receive(same, times: 3)
        #expect(model.state == .idle)
        #expect(owned.owned(eevee.id) == ["normal": 1])
        #expect(answers.all == [eevee])
    }

    @Test func onlyAFoundCard() {
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        model.discard()
        #expect(model.state == .choose([pineco, eevee]))
        #expect(answers.all.isEmpty)
    }
}

struct ScanAdding {
    let owned = portfolio()
    var model: ScanModel { _model }
    private let _model: ScanModel

    init() { _model = ScanModel(portfolio: owned, now: stepping()) }

    @Test func addAndUndo() {
        model.receive(accept(pineco))
        #expect(model.add())
        #expect(model.add())
        #expect(model.result?.addedCount == 2)
        #expect(model.result?.owned == ["normal": 2])
        model.undo()
        #expect(model.result?.addedCount == 1)
        #expect(owned.owned(pineco.id) == ["normal": 1])
        model.select(version: "reverse")
        #expect(model.result?.addedCount == 0)
        model.undo()
        #expect(owned.owned(pineco.id) == ["normal": 1])
        model.add()
        #expect(model.result?.owned == ["normal": 1, "reverse": 1])
        #expect(model.recent.first?.version == "reverse")
    }

    @Test func theSameCardAgainAddsNoDuplicate() {
        model.receive(accept(pineco))
        model.add()
        model.receive(another, times: 2)
        model.receive(accept(pineco))
        #expect(model.recent.count == 1)
        #expect(model.result?.addedCount == 1)
        model.receive(accept(eevee))
        model.receive(accept(pineco))
        #expect(model.recent.map(\.card) == [pineco, eevee, pineco])
        #expect(model.result?.addedCount == 0)
    }

    @Test func wrongCard() {
        model.receive(accept(eevee))
        model.receive(accept(pineco))
        model.add()
        model.reject()
        #expect(model.state == .looking)
        #expect(owned.entries.isEmpty)
        #expect(model.recent.map(\.card) == [eevee])
        #expect(!model.add())
    }

    @Test func aFailedAddDoesNotLookAdded() {
        let model = ScanModel(portfolio: Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged })
        model.receive(accept(pineco))
        #expect(!model.add())
        #expect(model.result?.addedCount == 0)
        #expect(model.result?.owned == [:])
    }
}

/// A card that isn't known, whose picture cards in other languages have.
struct KnownPictures {
    private let japanese = card("moss2-041", name: "フェルノクス", language: "ja"), english = card("moss2-041", name: "Fernox")
    private let other = card("moss2-107", name: "フェルノクスex", language: "ja")

    private let model = ScanModel(portfolio: portfolio(), log: nil)

    private var held: ScanUpdate { ScanUpdate(present: true, other: true, foreign: .simplified, samePicture: [japanese, english]) }
    private var shown: ScanModel.State { .knownPicture(.simplified, [japanese, english]) }

    @Test func staysAfterTheCardHasLeftAndWhileItIsThere() {
        model.receive(held)
        #expect(model.state == shown && model.offer == nil)
        // In another order it is the same cards, which stay where they are.
        model.receive(ScanUpdate(present: true, other: true, foreign: .simplified, samePicture: [english, japanese]), times: 5)
        model.receive(nothing, times: 30)
        #expect(model.state == shown)
    }

    @Test func goesWhenAnotherCardIsHeldUpTwice() {
        model.receive(held, times: 3)
        model.receive(another)
        #expect(model.state == shown)
        model.receive(another)
        #expect(model.state == .looking)
    }

    @Test func anotherSuchCardTakesItsPlace() {
        let next = ScanUpdate(present: true, other: true, foreign: .simplified, samePicture: [other])
        model.receive(held)
        model.receive(nothing)
        model.receive(next)
        #expect(model.state == shown)
        model.receive(next)
        #expect(model.state == .knownPicture(.simplified, [other]))
    }

    @Test func goesWhenACardIsFoundOrAskedAbout() {
        model.receive(held)
        model.receive(accept(pineco))
        #expect(model.result?.card == pineco)
        model.discard()
        model.receive(held)
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        #expect(model.state == .choose([pineco, eevee]))
    }

    @Test func putAwayItIsNotShownWhileTheCardIsStillHeldUp() {
        model.receive(held)
        model.leaveKnownPicture()
        #expect(model.state == .idle)
        model.receive(held, times: 5)
        model.receive(nothing, times: 4)
        model.receive(held)
        #expect(model.state == .idle)
    }

    @Test func itIsShownAgainAfterTheCardHasBeenAway() {
        model.receive(held)
        model.leaveKnownPicture()
        model.receive(nothing, times: 5)
        model.receive(held)
        #expect(model.state == shown)
    }

    @Test func itIsShownAgainAfterSomethingElse() {
        model.receive(held)
        model.leaveKnownPicture()
        model.receive(another)
        #expect(model.state == .looking)
        model.receive(held)
        #expect(model.state == shown)
    }

    @Test func aCloserLookAddsNothing() {
        model.receive(held)
        model.lookCloser(other)
        #expect(model.closerLook == nil)
        model.lookCloser(english)
        #expect(model.closerLook == english)
        #expect(!model.receive(accept(pineco)))
        #expect(!model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true)))
        #expect(model.receive(another))
        model.receive(another)
        #expect(model.state == shown)
        #expect(!model.add() && !model.addPreviewed(version: "normal"))
        #expect(model.recent.isEmpty && model.portfolio.entries.isEmpty)
        model.closeCloserLook()
        #expect(model.closerLook == nil && model.state == shown)
    }

    @Test func aLanguageThatIsComingWins() {
        let model = ScanModel(portfolio: portfolio(), known: KnownCards(coming: ["zh-cn"]))
        model.receive(held)
        #expect(model.state == .otherLanguage(.simplified, coming: true))
        model.lookCloser(english)
        #expect(model.closerLook == nil)
        // It goes like any message.
        model.receive(nothing, times: 5)
        #expect(model.state == .idle)
    }

    @Test func aCardWhoseTextCannotBeRead() {
        var update = held
        update.foreign = nil
        model.receive(update)
        #expect(model.state == .knownPicture(nil, [japanese, english]))
        // The language is added when it can be read after all, and not taken away again.
        model.receive(held)
        #expect(model.state == shown)
        model.receive(update)
        #expect(model.state == shown)
        // It can be in any language, so also in one that is still coming.
        let model = ScanModel(portfolio: portfolio(), known: KnownCards(coming: ["ja"]))
        model.receive(update)
        #expect(model.state == .otherLanguage(nil, coming: true))
    }

    @Test func aNumberFromNoSetWhileCardsAreComing() {
        let model = ScanModel(portfolio: portfolio(), known: KnownCards(coming: ["zh-tw"]))
        model.receive(ScanUpdate(present: true, other: true, unknownNumber: "12/86"))
        #expect(model.state == .unknownSet("12/86", coming: true))
    }

    @Test func inTradeModeItGoesWithTheCard() {
        model.setTrading(true)
        model.receive(held)
        #expect(model.state == shown)
        model.lookCloser(english)
        #expect(model.closerLook == nil)
        model.receive(ScanUpdate(foreign: .simplified, samePicture: [japanese, english]), times: 5)
        #expect(model.state == .idle && model.trade.cards.isEmpty)
    }
}
