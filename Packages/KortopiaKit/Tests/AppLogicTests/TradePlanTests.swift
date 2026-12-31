import CardScanner
import Foundation
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee"), heracross = card("sv01-002", name: "Heracross", versions: ["holo"])

private func ours(_ card: Card, _ version: String = "normal", _ condition: String = "", copy: String? = nil, numberOnly: Bool = false,
                  place: Int) -> TradeCard {
    TradeCard(card: SavedCard(card), side: .ours, version: version, condition: condition, copy: copy, numberOnly: numberOnly, place: place)
}

private func theirs(_ card: Card, _ version: String = "normal", _ condition: String = "", place: Int) -> TradeCard {
    TradeCard(card: SavedCard(card), side: .theirs, version: version, condition: condition, place: place)
}

private extension Trading {
    func plan(_ cards: [TradeCard]) -> TradePlan { TradePlan(cards: cards, entries: owned.entries) }
}

/// The copy each of our cards takes, in the comparison's order.
private func taken(_ plan: TradePlan) -> [String?] {
    plan.ours.map { if case .out(let copy) = $0.fate { copy.id } else { nil } }
}

struct TradePlanCopies {
    @Test func theCopyThatIsMeant() throws {
        let trading = try Trading()
        let meant = trading.own(pineco, "normal", "good")
        trading.own(pineco, "normal", "good")
        trading.own(pineco, "normal", "good")
        let plan = trading.plan([ours(pineco, "normal", "good", copy: meant, place: 1)])
        #expect(plan.taking == [ShownCopy(id: meant, cardID: pineco.id, version: "normal", condition: "good", grading: nil)])
        #expect(!plan.ours[0].differs && plan.missing == 0 && !plan.changesNothing)
    }

    @Test(arguments: [nil, "gone"])
    func withoutItTheNewestLikeIt(_ meant: String?) throws {
        let trading = try Trading()
        trading.own(pineco, "normal", "good")
        let newest = trading.own(pineco, "normal", "good")
        trading.own(pineco, "normal", "played")
        let plan = trading.plan([ours(pineco, "normal", "good", copy: meant, place: 1)])
        #expect(taken(plan) == [newest] && !plan.ours[0].differs)
    }

    @Test func theMeantCopyInAnotherConditionIsNotPreferred() throws {
        let trading = try Trading()
        let like = trading.own(pineco, "normal", "good")
        let meant = trading.own(pineco, "normal", "played")
        #expect(taken(trading.plan([ours(pineco, "normal", "good", copy: meant, place: 1)])) == [like])
    }

    @Test func inAnotherConditionOneThatIsNotSetComesFirst() throws {
        let trading = try Trading()
        trading.own(pineco, "normal", "played")
        trading.own(pineco, "normal", "played")
        let unset = trading.own(pineco)
        trading.own(pineco, "normal", "poor")
        let plan = trading.plan([ours(pineco, "normal", "good", place: 1)])
        #expect(taken(plan) == [unset] && plan.ours[0].differs)
        #expect(plan.taking.map(\.condition) == [""])
    }

    @Test func elseTheNewestOfTheConditionThereAreMostOf() throws {
        let trading = try Trading()
        trading.own(pineco, "normal", "played")
        let meant = trading.own(pineco, "normal", "played")
        trading.own(pineco, "normal", "poor")
        let plan = trading.plan([ours(pineco, place: 1)])
        #expect(taken(plan) == [meant] && plan.ours[0].differs)
    }

    @Test func allCardsHaveTheirTurnBeforeTheNextStep() throws {
        let trading = try Trading()
        let only = trading.own(pineco, "normal", "good")
        // The one above would take it in a later step than the one below, whose it is.
        #expect(taken(trading.plan([ours(pineco, "normal", "played", place: 2), ours(pineco, "normal", "good", place: 1)])) == [nil, only])
        #expect(taken(trading.plan([ours(pineco, "normal", "good", place: 2), ours(pineco, "normal", "good", copy: only, place: 1)])) == [nil, only])
    }

    @Test func theHighestPlaceChoosesFirstAndNoCopyIsTakenTwice() throws {
        let trading = try Trading()
        let older = trading.own(pineco, "normal", "good"), newer = trading.own(pineco, "normal", "good")
        let like = trading.plan([ours(pineco, "normal", "good", place: 1), ours(pineco, "normal", "good", place: 2)])
        #expect(like.ours.map(\.card.place) == [2, 1] && taken(like) == [newer, older])
        let other = trading.plan([ours(pineco, "normal", "poor", place: 1), ours(pineco, "normal", "poor", place: 2),
                                  ours(pineco, "normal", "poor", place: 3)])
        #expect(taken(other) == [newer, older, nil] && other.ours[2].fate == .missing(.tooFew(2)))
    }

    @Test func neverAnotherVersion() throws {
        let trading = try Trading()
        let three = card("sv01-005", versions: ["normal", "reverse", "holo"])
        trading.own(three, "holo")
        trading.own(three, "normal")
        trading.own(eevee, "cosmos")
        let plan = trading.plan([ours(three, "reverse", place: 3), ours(eevee, "normal", place: 2), ours(heracross, "holo", place: 1)])
        #expect(plan.taking.isEmpty && plan.missing == 3 && plan.changesNothing)
        #expect(plan.ours.map(\.fate) == [.missing(.otherVersions(["normal", "holo"])), .missing(.otherVersions(["cosmos"])), .missing(.none)])
    }

    @Test func onlyTheirsIsAChange() throws {
        let plan = try Trading().plan([theirs(pineco, place: 1)])
        #expect(!plan.changesNothing && plan.theirs.count == 1 && plan.missing == 0)
        #expect(try Trading().plan([]).changesNothing)
    }
}

struct TradePlanRows {
    @Test func whatNeedsAttentionComesFirstAndEqualCardsAreTogether() throws {
        let trading = try Trading()
        trading.own(pineco, "normal", "good")
        trading.own(pineco, "normal", "good")
        trading.own(eevee, "normal", "played")
        trading.own(eevee, "normal", "played")
        let cards = [ours(pineco, "normal", "good", place: 9), ours(eevee, "normal", "good", place: 8), ours(heracross, "holo", place: 7),
                     ours(pineco, "normal", "good", place: 6), ours(eevee, "normal", "good", place: 5), ours(heracross, "holo", place: 4),
                     theirs(heracross, "holo", place: 3), theirs(pineco, place: 2), theirs(heracross, "holo", place: 1)]
        let plan = trading.plan(cards)
        let out = plan.outRows
        #expect(out.map(\.card) == [cards[2], cards[1], cards[0]])
        #expect(out.map(\.count) == [2, 2, 2])
        #expect(out.map(\.condition) == ["", "played", "good"])
        #expect(out.map(\.differs) == [false, true, false])
        #expect(out[0].fate == .missing(.none) && out[0].id == cards[2].id)
        #expect(plan.inRows.map(\.card) == [cards[6], cards[7]] && plan.inRows.map(\.count) == [2, 1])
        #expect(plan.inRows.allSatisfy { $0.fate == nil && !$0.differs })
    }

    /// What differs in any way that is shown is a row of its own.
    @Test func unlikeCardsAreNotTogether() throws {
        let trading = try Trading()
        trading.own(pineco, "normal", "good")
        trading.own(pineco)
        // Same card and condition in the comparison: one takes a copy in that condition, one in another, and one none.
        let plan = trading.plan([ours(pineco, "normal", "good", place: 3), ours(pineco, "normal", "good", place: 2),
                                 ours(pineco, "normal", "good", place: 1)])
        #expect(plan.outRows.map(\.count) == [1, 1, 1])
        #expect(plan.outRows.map(\.condition) == ["good", "", "good"])
        #expect(plan.outRows.map(\.differs) == [false, true, false])
        #expect(plan.outRows[0].fate == .missing(.tooFew(2)))
        let coming = trading.plan([theirs(pineco, place: 4), theirs(pineco, "reverse", place: 3), theirs(pineco, "normal", "good", place: 2),
                                   TradeCard(card: SavedCard(pineco), side: .theirs, version: "normal", numberOnly: true, place: 1)])
        #expect(coming.inRows.map(\.count) == [1, 1, 1, 1])
    }
}
