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

    @Test func unknownSet() {
        model.receive(ScanUpdate(present: true, other: true, unknownNumber: "12/86"))
        #expect(model.state == .unknownSet("12/86"))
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

    @Test func choosing() {
        var told: Card?
        let model = ScanModel(portfolio: portfolio()) { told = $0 }
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        model.receive(nothing, times: 10)
        #expect(model.state == .choose([pineco, eevee]))
        model.pick(eevee)
        #expect(model.result?.card == eevee)
        #expect(told == eevee)
        #expect(model.recent.map(\.card) == [eevee])
    }

    @Test func choicesGoForAnotherCard() {
        model.receive(ScanUpdate(event: .choose([pineco, eevee]), present: true))
        model.receive(another, times: 2)
        #expect(model.state == .looking)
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
        model.receive(accept(pineco))
        #expect(model.state == .failed("no cards"))
    }
}

struct ScanAdding {
    let owned = portfolio()
    var model: ScanModel { _model }
    private let _model: ScanModel

    init() { _model = ScanModel(portfolio: owned) }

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
        let model = ScanModel(portfolio: Portfolio(source: NoPrices()) { throw PortfolioError.damaged })
        model.receive(accept(pineco))
        #expect(!model.add())
        #expect(model.result?.addedCount == 0)
        #expect(model.result?.owned == [:])
    }
}
