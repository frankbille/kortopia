import CardScanner
import CoreImage
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee"), heracross = card("sv01-002", name: "Heracross", versions: ["holo"])

/// The scan screen with a log, and scans as the recogniser saves and reports them.
private final class Answering {
    let directory = FileManager.default.temporaryDirectory.appending(path: "ScanAnswersTests-\(UUID().uuidString)")
    let log: ScanLog
    let database: PortfolioDatabase
    let owned: Portfolio
    let model: ScanModel
    let clock = TradeClock()

    init(_ database: PortfolioDatabase? = nil, directory: URL? = nil, clock: (() -> Date)? = nil) throws {
        log = ScanLog(directory: directory ?? self.directory)
        self.database = try database ?? .inMemory()
        owned = portfolio(self.database)
        model = ScanModel(portfolio: owned, log: log, now: clock ?? stepping())
    }

    private func save(_ card: Card, _ stamp: String) {
        log.scan(card, how: .number, ms: 1, frames: 1, result: FrameResult(), cards: 3, stamp: stamp,
                 frame: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)))
    }

    @discardableResult
    func see(_ card: Card, _ stamp: String, alike: [Card] = []) -> Bool {
        save(card, stamp)
        return model.receive(ScanUpdate(event: .accept(card, how: .number), present: true, stamp: stamp, alike: alike))
    }

    func ask(_ cards: [Card], _ stamp: String) {
        log.choose(cards, result: FrameResult(), cards: 3, stamp: stamp, frame: CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)))
        model.receive(ScanUpdate(event: .choose(cards), present: true, stamp: stamp, alike: cards))
    }

    private var file: Data {
        log.flush()
        return (try? Data(contentsOf: log.directory.appending(path: "log.jsonl"))) ?? Data()
    }

    /// What is known about each saved scan, by its stamp.
    var truth: [String: SavedScan.Truth] { Dictionary(uniqueKeysWithValues: SavedScan.read(file).map { ($0.frame, $0.truth) }) }

    /// What was said after the scans, such as "wrong 1 sv01-001".
    var said: [String] {
        file.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(ScanLogLine.self, from: $0) }
            .filter { ![.scan, .choose, .abandoned].contains($0.event) }
            .map { [$0.event.rawValue, $0.frame, $0.card].compactMap { $0 }.joined(separator: " ") }
    }

    var result: ScanResult? { if case .found(let result) = model.state { result } else { nil } }

    var copies: [String] { owned.entries.flatMap { $0.copies.map(\.id) } }

    // Trades.

    func trading() { model.setTrading(true) }

    func wait() { clock.time += 1 }

    @discardableResult
    func finish() -> Bool {
        wait()
        guard model.trade.review() else { return false }
        wait()
        let done = model.trade.plan.map(model.trade.finish) ?? false
        wait()
        return done
    }

    @discardableResult
    func undoTrade() -> Bool {
        wait()
        return model.trade.undoFinished()
    }

    static func trader(_ database: PortfolioDatabase? = nil, directory: URL? = nil) throws -> Answering {
        let clock = TradeClock()
        let answering = try Answering(database, directory: directory) { clock.time += 1; return clock.time }
        answering.trading()
        return answering
    }
}

/// Which saved scans the portfolio says the answer of.
struct ScanAnswerTests {
    private let answering: Answering
    private var model: ScanModel { answering.model }
    private var owned: Portfolio { answering.owned }

    init() throws { answering = try Answering() }

    @Test func addingConfirmsAndUndoTakesItBack() {
        answering.see(pineco, "1")
        #expect(answering.truth == ["1": .unknown])
        model.add()
        #expect(answering.truth == ["1": .confirmed(pineco.id)])
        model.undo()
        #expect(answering.truth == ["1": .unknown])
        model.add()
        #expect(answering.said == ["confirmed 1 sv01-001", "undone 1", "confirmed 1 sv01-001"])
    }

    @Test func oneCopyLeftIsEnough() {
        answering.see(pineco, "1")
        model.add()
        model.add()
        model.undo()
        #expect(answering.truth == ["1": .confirmed(pineco.id)])
        model.undo()
        #expect(answering.truth == ["1": .unknown])
        #expect(answering.said == ["confirmed 1 sv01-001", "undone 1"])
    }

    @Test func eachScanByItself() {
        answering.see(pineco, "1")
        model.add()
        answering.see(eevee, "2")
        model.add()
        model.undo()
        #expect(answering.truth == ["1": .confirmed(pineco.id), "2": .unknown])
    }

    @Test func addedFromTheScannedCardsLongAfter() throws {
        answering.see(pineco, "1")
        answering.see(eevee, "2")
        model.discard()
        let first = try #require(model.recent.last)
        #expect(model.add(to: first.id, version: "reverse"))
        #expect(answering.truth == ["1": .confirmed(pineco.id), "2": .unknown])
        #expect(model.undo(from: first.id, version: "reverse"))
        #expect(answering.truth == ["1": .unknown, "2": .unknown])
    }

    @Test func addedFromTheLargerViewAndInTwoVersions() {
        answering.see(pineco, "1")
        model.previewFound()
        model.addPreviewed(version: "normal")
        #expect(answering.truth == ["1": .confirmed(pineco.id)])
        model.select(version: "reverse")
        model.add()
        model.undo()
        model.select(version: "normal")
        #expect(answering.truth == ["1": .confirmed(pineco.id)])
        model.undo()
        #expect(answering.said == ["confirmed 1 sv01-001", "undone 1"])
    }

    @Test func aVersionChangedOnTheCardsPageKeepsTheAnswer() throws {
        answering.see(pineco, "1")
        model.add()
        owned.changeVersion(of: try #require(owned.entries.first), to: "reverse")
        #expect(owned.additions.map(\.version) == ["reverse"])
        #expect(answering.said == ["confirmed 1 sv01-001"])
    }

    @Test func removedOnTheCardsPage() throws {
        answering.see(pineco, "1")
        model.add()
        owned.remove(try #require(owned.entries.first))
        #expect(answering.truth == ["1": .unknown])
    }

    @Test func removedByAnotherDevice() async throws {
        answering.see(pineco, "1")
        model.add()
        try answering.database.remove(answering.copies)
        await owned.reload()
        #expect(answering.truth == ["1": .unknown])
    }

    @Test func aCopyThatWasNotAddedFromAScanSaysNothing() {
        answering.see(pineco, "1")
        owned.add(pineco, version: "normal")
        _ = owned.add(SavedCard(pineco), version: "normal")
        #expect(answering.said == [])
        #expect(answering.truth == ["1": .unknown])
    }

    @Test func aChoiceSaysNothingUntilItIsAdded() {
        answering.ask([pineco, eevee], "1")
        model.preview(eevee)
        model.closePreview()
        model.leaveChoices()
        #expect(answering.said == [])
        answering.ask([pineco, eevee], "2")
        model.preview(eevee)
        model.addPreviewed(version: "normal")
        #expect(answering.said == ["confirmed 2 sv08.5-074", "picked 2 sv08.5-074"])
        #expect(model.recent.first?.alike == [pineco])
        model.undo()
        #expect(answering.truth == ["1": .unknown, "2": .unknown])
    }

    @Test func discardingAndRemovingFromTheListSayNothing() {
        answering.see(pineco, "1")
        model.discard()
        answering.see(eevee, "2")
        model.add()
        model.removeAll()
        #expect(answering.said == ["confirmed 2 sv08.5-074"])
    }

    @Test func theSameCardReportedAgain() {
        answering.see(pineco, "1")
        model.add()
        answering.see(pineco, "2", alike: [eevee])
        #expect(model.recent.count == 1 && model.recent.first?.stamp == "2" && model.recent.first?.alike == [eevee])
        #expect(answering.truth == ["1": .confirmed(pineco.id), "2": .unknown])
        model.add()
        model.undo()
        #expect(answering.truth == ["1": .confirmed(pineco.id), "2": .unknown])
        model.undo()
        #expect(answering.truth == ["1": .unknown, "2": .unknown])
    }

    // MARK: Wrong card

    @Test func wrongWithoutCopies() throws {
        answering.see(pineco, "1", alike: [eevee, heracross])
        model.reject()
        let rejected = try #require(model.rejected)
        #expect(rejected.card == pineco && rejected.alike.map(\.id) == [eevee.id, heracross.id])
        #expect(model.state == .looking && model.recent.isEmpty)
        #expect(answering.truth == ["1": .wrong])
    }

    @Test func wrongWithCopiesAndSkipped() {
        answering.see(pineco, "1")
        model.add()
        model.add()
        model.reject()
        #expect(owned.entries.isEmpty)
        model.skipRejected()
        #expect(model.rejected == nil && model.state == .looking && model.recent.isEmpty)
        #expect(answering.truth == ["1": .wrong])
    }

    @Test func wrongFromTheLargerViewClosesIt() {
        answering.see(pineco, "1")
        model.previewFound()
        model.reject()
        #expect(model.previewed == nil && model.rejected != nil)
    }

    @Test func nothingIsReportedWhileSearching() {
        answering.see(pineco, "1")
        model.reject()
        #expect(!answering.see(eevee, "2"))
        #expect(!model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true)))
        #expect(model.receive(ScanUpdate(present: true, other: true)))
        #expect(model.receive(ScanUpdate(failure: "no graphics")))
        #expect(model.state == .looking && model.recent.isEmpty && model.foundCount == 1)
        model.setTrading(true)
        #expect(model.rejected == nil)
    }

    @Test func corrected() throws {
        answering.see(pineco, "1", alike: [eevee])
        model.add()
        model.reject()
        model.correct(SavedCard(heracross))
        #expect(model.rejected == nil && answering.result?.card == heracross && answering.result?.numberOnly == false)
        #expect(model.foundCount == 2 && model.recent.map(\.card) == [heracross])
        let row = try #require(model.recent.first)
        #expect(row.stamp == "1" && row.insteadOf == pineco.id && row.alike == [eevee, pineco])
        #expect(answering.truth == ["1": .corrected(heracross.id)])
        let said = answering.said
        #expect(model.add())
        #expect(model.undo())
        #expect(answering.said == said)
    }

    @Test func wrongAgainAfterACorrection() throws {
        answering.see(pineco, "1")
        model.reject()
        model.correct(SavedCard(eevee))
        model.reject()
        #expect(model.rejected?.card.id == eevee.id && model.rejected?.alike.map(\.id) == [pineco.id])
        #expect(answering.truth == ["1": .wrong])
        model.correct(SavedCard(heracross))
        #expect(answering.truth == ["1": .corrected(heracross.id)])
    }

    @Test func correctedWithTheSameCardIsAMistake() {
        answering.see(pineco, "1")
        model.reject()
        model.correct(SavedCard(pineco))
        #expect(model.rejected == nil && answering.result?.card == pineco && model.foundCount == 1)
        #expect(answering.truth == ["1": .unknown])
    }

    @Test func kept() throws {
        answering.see(eevee, "0")
        answering.see(pineco, "1", alike: [eevee])
        model.add()
        model.select(version: "reverse")
        model.add()
        let entry = try #require(owned.entries.first { $0.version == "normal" })
        owned.setCondition("played", of: entry.copies, in: entry)
        model.remove([try #require(model.recent.last).id])
        let before = (state: model.state, recent: model.recent, owned: owned.entries.map { [$0.version] + $0.copies.map(\.condition) })
        model.reject()
        #expect(owned.entries.isEmpty)
        model.keepRejected()
        #expect(model.rejected == nil && model.state == before.state && model.recent == before.recent && model.foundCount == 2)
        #expect(owned.entries.map { [$0.version] + $0.copies.map(\.condition) }.sorted { $0[0] < $1[0] } == before.owned.sorted { $0[0] < $1[0] })
        #expect(model.lastRemoval == 1)
        #expect(answering.truth == ["0": .unknown, "1": .confirmed(pineco.id)])
        #expect(answering.said == ["confirmed 1 sv01-001", "undone 1", "wrong 1 sv01-001", "confirmed 1 sv01-001"])
        // The copies are of the scan still.
        #expect(answering.result?.added == ["normal": 1, "reverse": 1])
    }

    @Test func keptWithoutCopies() {
        answering.see(pineco, "1")
        model.reject()
        model.keepRejected()
        #expect(answering.result?.card == pineco && owned.entries.isEmpty)
        #expect(answering.truth == ["1": .unknown])
    }

    @Test func keptAfterACorrection() {
        answering.see(pineco, "1")
        model.reject()
        model.correct(SavedCard(eevee))
        model.add()
        model.reject()
        model.keepRejected()
        #expect(answering.result?.card.id == eevee.id && answering.result?.addedCount == 1)
        #expect(answering.truth == ["1": .corrected(eevee.id)])
    }

    @Test func tappedTwice() throws {
        let time = Date(timeIntervalSince1970: 0)
        let answering = try Answering { time }
        let model = answering.model
        answering.see(pineco, "1")
        model.reject()
        model.keepRejected()
        #expect(!model.add())
        model.reject()
        model.correct(SavedCard(eevee))
        #expect(answering.result != nil && !model.add())
        #expect(answering.owned.entries.isEmpty)
    }

    @Test func aFailedSave() {
        answering.see(pineco, "1")
        model.add()
        answering.database.close()
        let before = model.state
        model.reject()
        #expect(model.rejected == nil && model.state == before && model.recent.map(\.card) == [pineco] && owned.saveFailed)
        #expect(answering.truth == ["1": .confirmed(pineco.id)])
    }

    @Test func aFailedSaveOfWhatIsKept() {
        answering.see(pineco, "1")
        model.add()
        model.reject()
        answering.database.close()
        model.keepRejected()
        #expect(model.rejected != nil && model.recent.isEmpty && owned.saveFailed)
        #expect(answering.truth == ["1": .wrong])
    }

    /// The copy is from the first saved scan, and "Wrong card" was about the second.
    @Test func keptAfterTheSameCardWasReportedAgain() {
        answering.see(pineco, "1")
        model.add()
        answering.see(pineco, "2")
        model.reject()
        #expect(answering.truth == ["1": .unknown, "2": .wrong])
        model.keepRejected()
        #expect(answering.truth == ["1": .confirmed(pineco.id), "2": .unknown])
    }

    @Test func theRejectedCardStillInTheHand() {
        answering.see(pineco, "1")
        model.reject()
        model.correct(SavedCard(eevee))
        model.receive(ScanUpdate(present: true, other: true))
        #expect(answering.see(pineco, "2"))
        model.receive(ScanUpdate(present: true, other: true))
        #expect(answering.result?.card.id == eevee.id && model.foundCount == 2 && model.recent.count == 1)
        // Once the result has gone, it is a card like any other.
        model.receive(ScanUpdate(present: true, other: true))
        model.receive(ScanUpdate(present: true, other: true))
        #expect(model.state == .looking)
        answering.see(pineco, "3")
        #expect(answering.result?.card == pineco)
    }

    @Test func withoutSavedScansNothingIsSaid() {
        model.receive(ScanUpdate(event: .accept(pineco, how: .number), present: true))
        model.add()
        model.reject()
        model.correct(SavedCard(eevee))
        #expect(answering.said == ["wrong sv01-001"])
    }
}

/// The same for the cards of a trade.
struct ScanTradeAnswerTests {
    @Test func finishingConfirmsTheirSideOnlyAndUndoTakesItBack() throws {
        let answering = try Answering.trader()
        answering.owned.add(pineco, version: "normal")
        answering.see(pineco, "1")
        answering.see(eevee, "2")
        #expect(answering.model.trade.cards.map(\.stamp) == ["2", "1"])
        #expect(answering.said == [])
        #expect(answering.finish())
        #expect(answering.truth == ["1": .unknown, "2": .confirmed(eevee.id)])
        #expect(answering.undoTrade())
        #expect(answering.truth == ["1": .unknown, "2": .unknown])
        #expect(answering.finish())
        #expect(answering.truth == ["1": .unknown, "2": .confirmed(eevee.id)])
        #expect(answering.said == ["confirmed 2 sv08.5-074", "undone 2", "confirmed 2 sv08.5-074"])
    }

    @Test func theAppClosedInBetween() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ScanTrade-\(UUID().uuidString).sqlite")
        let first = try Answering.trader(PortfolioDatabase(url: url, owner: "mira"))
        first.see(eevee, "1")
        first.log.flush()
        first.database.close()
        let second = try Answering.trader(PortfolioDatabase(url: url, owner: "mira"), directory: first.log.directory)
        #expect(second.finish())
        #expect(second.truth == ["1": .confirmed(eevee.id)])
        #expect(second.undoTrade())
        #expect(second.truth == ["1": .unknown])
    }

    @Test func aCardThatWasAddedFromAScanAndThenTradedAwayWasRight() throws {
        let answering = try Answering.trader()
        answering.model.setTrading(false)
        answering.see(pineco, "1")
        #expect(answering.model.add())
        answering.trading()
        answering.see(pineco, "2")
        #expect(answering.model.trade.cards.map(\.side) == [.ours])
        #expect(answering.finish())
        #expect(answering.copies.isEmpty)
        #expect(answering.truth == ["1": .confirmed(pineco.id), "2": .unknown])
        #expect(answering.undoTrade())
        #expect(answering.copies.count == 1 && answering.owned.additions.count == 1)
        #expect(answering.said == ["confirmed 1 sv01-001"])
        // It is an addition again.
        answering.owned.remove(try #require(answering.owned.entries.first))
        #expect(answering.truth == ["1": .unknown, "2": .unknown])
    }

    @Test func aTradeThatIsNotSavedChangesNothing() throws {
        let answering = try Answering.trader()
        answering.see(eevee, "1")
        answering.wait()
        #expect(answering.model.trade.review())
        answering.database.close()
        answering.wait()
        #expect(!(answering.model.trade.plan.map(answering.model.trade.finish) ?? false))
        #expect(answering.said == [] && answering.owned.saveFailed)
    }

    @Test func aChoiceInTradeMode() throws {
        let answering = try Answering.trader()
        answering.ask([pineco, eevee], "1")
        answering.model.preview(eevee)
        answering.model.addPreviewed(version: "normal")
        #expect(answering.model.trade.cards.map(\.stamp) == ["1"])
        #expect(answering.said == ["picked 1 sv08.5-074"])
        #expect(answering.finish())
        #expect(answering.truth == ["1": .confirmed(eevee.id)])
    }
}
