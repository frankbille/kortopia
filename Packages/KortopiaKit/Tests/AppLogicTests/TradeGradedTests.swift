import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let pineco = card()
private let one = psa("9", "00001"), two = psa("9", "00002")

/// Owned copies, the last one newest, and their ids.
private func setup(_ copies: [(String, Grading?)], version: String = "normal") throws -> (Trading, [String]) {
    let database = try gradingDatabase()
    let ids = try copies.map { try addCopy(database, pineco, version, $0.0, $0.1) }
    let trading = try Trading(prices: [pineco.id: [euro(10), euro(20, "reverse")]], database: database)
    trading.owned.prices.load([pineco.id])
    return (trading, ids)
}

private func ours(_ grading: Grading? = nil, _ condition: String = "", copy: String? = nil, place: Int = 1) -> TradeCard {
    TradeCard(card: SavedCard(pineco), side: .ours, version: "normal", condition: condition, grading: grading, copy: copy, place: place)
}

private func taken(_ plan: TradePlan) -> [String?] {
    plan.ours.map { if case .out(let copy) = $0.fate { copy.id } else { nil } }
}

private func missing(_ plan: TradePlan) -> [TradePlan.Missing?] {
    plan.ours.map { if case .missing(let why) = $0.fate { why } else { nil } }
}

struct TradeSlabs {
    @Test func aSlabIsOnlyGuessedWhenThereIsNothingElse() throws {
        let (trading, ids) = try setup([("poor", nil), ("", one), ("", two)])
        trading.scan(pineco)
        #expect(trading.top.copy == ids[0] && trading.top.grading == nil && trading.top.condition == "poor")
        trading.away(1)
        trading.scan(pineco)
        #expect(trading.top.copy == ids[2] && trading.top.grading == two && !trading.top.conditionChosen)
        #expect(trading.trade.row(trading.top.id)?.worth == Portfolio.Worth(cents: 1000, calculated: false, asUngraded: true))
        #expect(trading.trade.comparison.ours.cents == 1300)
    }

    @Test func alsoWhenTheOtherVersionIsNotGraded() throws {
        let (trading, ids) = try setup([("", one), ("", two)])
        try addCopy(trading.database, pineco, "reverse")
        let owned = portfolio(trading.database)
        let trade = Trade(portfolio: owned)
        trade.turnOn()
        trade.scanned(pineco)
        #expect(trade.cards[0].version == "reverse" && trade.cards[0].grading == nil && !ids.contains(trade.cards[0].copy ?? ""))
    }

    @Test func choosingASlabAConditionAndTheOtherSide() throws {
        let (trading, ids) = try setup([("poor", nil), ("good", one), ("", two)])
        trading.scan(pineco)
        let id = trading.top.id
        #expect(trading.trade.gradings(for: id) == [one, two])
        trading.trade.setGrading(one, of: id)
        #expect(trading.top.copy == ids[1] && trading.top.grading == one && trading.top.conditionChosen && trading.top.versionChosen)
        #expect(try trading.database.tradeCards() == trading.trade.cards)
        trading.trade.setCondition("poor", of: id)
        #expect(trading.top.copy == ids[0] && trading.top.grading == nil)
        trading.trade.setCondition("good", of: id) // only the slab has it
        #expect(trading.top.copy == nil && trading.top.grading == nil)
        trading.trade.setGrading(two, of: id)
        trading.wait()
        trading.trade.move(id)
        #expect(trading.top.grading == nil && trading.top.copy == nil && trading.top.condition == "" && !trading.top.conditionChosen)
        #expect(trading.trade.gradings(for: id).isEmpty)
        trading.trade.setGrading(one, of: id)
        #expect(trading.top.grading == nil)
        trading.wait()
        trading.trade.move(id)
        #expect(trading.top.copy == ids[0] && trading.top.grading == nil)
    }

    @Test func theMenuLeavesOutWhatOthersMean() throws {
        let (trading, _) = try setup([("", one), ("", two)])
        trading.scan(pineco)
        let first = trading.top.id
        trading.away(1)
        trading.scan(pineco)
        #expect(trading.trade.gradings(for: first) == [trading.trade.row(first)!.card.grading!])
    }

    @Test func aChosenSlabIsOfItsVersion() throws {
        let (trading, _) = try setup([("", one)])
        let reverse = try addCopy(trading.database, pineco, "reverse")
        let owned = portfolio(trading.database)
        let trade = Trade(portfolio: owned, now: { trading.clock.time })
        trade.turnOn()
        trade.scanned(pineco)
        let id = trade.cards[0].id
        trade.setVersion("normal", of: id)
        trading.wait()
        trade.setGrading(one, of: id)
        trade.setVersion("reverse", of: id)
        #expect(trade.cards[0].copy == reverse && trade.cards[0].grading == nil)
    }

    @Test func followsItsCopyWhenItIsGraded() throws {
        let (trading, ids) = try setup([("poor", nil)])
        trading.scan(pineco)
        #expect(trading.trade.comparison.ours.cents == 300)
        let line = trading.owned.lines(of: pineco.id)[0]
        #expect(trading.owned.change(line, .one, .grading(one)) == .done)
        #expect(trading.top.copy == ids[0] && trading.top.grading == one && trading.trade.comparison.ours.cents == 1000)
    }

    @Test func finishingTakesTheSlabThatIsMeantAndUndoBringsItBack() throws {
        let (trading, ids) = try setup([("", two), ("good", one), ("", nil)])
        trading.scan(pineco)
        trading.trade.setGrading(one, of: trading.top.id)
        trading.wait()
        #expect(trading.trade.review())
        let plan = try #require(trading.trade.plan)
        #expect(plan.taking == [ShownCopy(id: ids[1], cardID: pineco.id, version: "normal", condition: "good", grading: one)])
        #expect(!plan.ours[0].differs && plan.outRows[0].grading == one && plan.outRows[0].condition == "" && !plan.outRows[0].differs)
        trading.wait()
        #expect(trading.trade.finish(plan))
        #expect(trading.owned.copy(ids[1]) == nil && trading.owned.copy(ids[0])?.grading == two)
        trading.wait()
        #expect(trading.trade.undoFinished())
        #expect(trading.owned.copy(ids[1])?.grading == one && trading.owned.copy(ids[1])?.condition == "good")
        #expect(trading.top.grading == one && trading.top.copy == ids[1])
    }
}

struct TradePlanSlabs {
    @Test func neverASlabForACardThatIsNotOneNorTheOtherWay() throws {
        let (trading, ids) = try setup([("poor", nil), ("good", one)])
        func plan(_ card: TradeCard) -> TradePlan { TradePlan(cards: [card], entries: trading.owned.entries, gradings: gradingList) }
        // In another condition, and not the slab with the right one.
        #expect(taken(plan(ours(nil, "good", copy: ids[1]))) == [ids[0]])
        #expect(taken(plan(ours(one))) == [ids[1]])
        #expect(missing(plan(ours(two))) == [.gradingGone(two)])
        #expect(missing(plan(ours(psa("9")))) == [.gradingGone(psa("9"))])
        #expect(missing(plan(ours(cgc()))) == [.gradingGone(cgc())])
    }

    @Test func whyACardCannotBeTaken() throws {
        let (slabs, _) = try setup([("", two), ("", cgc()), ("", one)])
        func plan(_ cards: [TradeCard], _ trading: Trading) -> TradePlan {
            TradePlan(cards: cards, entries: trading.owned.entries, gradings: gradingList)
        }
        #expect(missing(plan([ours()], slabs)) == [.onlyGraded([psa(), cgc()])])
        let (both, _) = try setup([("", nil), ("", one)])
        #expect(missing(plan([ours(place: 2), ours(place: 1)], both)) == [nil, .tooFewUngraded(1)])
        #expect(missing(plan([ours(one, place: 2), ours(one, place: 1)], both)) == [nil, .tooFew(1)])
        let (reverse, _) = try setup([("", one)], version: "reverse")
        #expect(missing(plan([ours(one)], reverse)) == [.otherVersions(["reverse"])])
        let (none, _) = try setup([])
        #expect(missing(plan([ours(one)], none)) == [TradePlan.Missing.none])
    }

    @Test func twoSlabsWithDifferentNumbersAreTwoRows() throws {
        let (trading, ids) = try setup([("", one), ("poor", two), ("", psa()), ("good", psa())])
        let plan = TradePlan(cards: [ours(one, place: 4), ours(two, place: 3), ours(psa(), place: 2), ours(psa(), "poor", place: 1)],
                             entries: trading.owned.entries, gradings: gradingList)
        #expect(taken(plan) == [ids[0], ids[1], ids[3], ids[2]])
        #expect(plan.outRows.map(\.grading) == [one, two, psa()] && plan.outRows.map(\.count) == [1, 1, 2])
        #expect(plan.outRows.allSatisfy { !$0.differs })
    }
}
