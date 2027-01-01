import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

/// A Saturday: a week before is 8 June, a month before 15 May (31 days), and a year before 365 days.
private nonisolated let today = Day("2030-06-15")!
private nonisolated func ago(_ days: Int) -> Day { Day(number: today.number - days) }

private nonisolated func day(_ days: Int, _ value: Int, _ fromPrices: Int? = nil) -> PortfolioDay {
    PortfolioDay(day: ago(days), value: value, fromPrices: fromPrices)
}

private func graph(_ days: [PortfolioDay], now: Int, priceDay: Day? = nil, today: Day = today, period: ValuePeriod = .all,
                   newCards: (Day) -> Int = { _ in 0 }) -> ValueGraph {
    ValueGraph(days, now: Double(now), priceDay: priceDay, today: today, period: period, newCards: newCards)
}

/// The whole change.
private func change(_ graph: ValueGraph) -> ValueGraph.Change { graph.change(to: graph.points.last!) }

private func amounts(_ graph: ValueGraph) -> [Int] { [change(graph).prices, change(graph).cards] }

struct GraphToday {
    @Test func theLastPointIsTheValueNowWithWhatPricesDidToday() {
        let graph = graph([day(2, 100), day(1, 150, 40), day(0, 170, 15)], now: 200, priceDay: today)
        #expect(graph.points.map(\.day) == [ago(2), ago(1), today])
        #expect(graph.points.map(\.value) == [100, 150, 200])
        #expect(graph.points.map(\.withoutPrices) == [100, 110, 145])
        #expect(change(graph) == .init(prices: 55, cards: 45, share: 55.0 / 145))
    }

    @Test(arguments: [ago(1), nil])
    func justAfterMidnightNothingHasChanged(priceDay: Day?) {
        let graph = graph([day(2, 100), day(1, 150, 40)], now: 150, priceDay: priceDay) { _ in 999 }
        #expect(graph.points.map(\.day) == [ago(2), ago(1), today])
        #expect(graph.points.map(\.value) == [100, 150, 150])
        #expect(amounts(graph) == [40, 10])
    }

    @Test func aCardAddedOfflineAMinuteAgoIsAllCards() {
        let graph = graph([day(1, 1000)], now: 1500, priceDay: ago(1)) { _ in 500 }
        #expect(change(graph) == .init(prices: 0, cards: 500, share: 0))
    }

    @Test func daysNewerThanThePricesOnThePhoneAreLeftOut() {
        let graph = graph([day(3, 100), day(2, 120, 20), day(1, 200, 80), day(0, 210, 10)], now: 125, priceDay: ago(2))
        #expect(graph.points.map(\.day) == [ago(3), ago(2), today])
        #expect(graph.points.map(\.value) == [100, 120, 125])
        #expect(amounts(graph) == [20, 5])
    }

    @Test func pricesNewerThanTheDaysAreWhatTheNewCardsDoNotExplain() {
        var asked: [Day] = []
        let graph = graph([day(2, 100), day(1, 150, 40)], now: 230, priceDay: today) {
            asked.append($0)
            return 30
        }
        #expect(asked == [ago(1)])
        // Today: 30 of the 80 are new cards.
        #expect(graph.points.map(\.withoutPrices) == [100, 110, 140])
        #expect(change(graph) == .init(prices: 90, cards: 40, share: 90.0 / 140))
    }

    @Test func todayIsNeverBeforeTheLastDay() {
        let graph = graph([day(1, 100), day(0, 120, 20), day(-1, 150, 30)], now: 160, priceDay: ago(-1))
        #expect(graph.points.map(\.day) == [ago(1), today, ago(-1)])
        #expect(graph.points.map(\.value) == [100, 120, 160])
        #expect(amounts(graph) == [50, 10])
    }

    @Test(arguments: [[], [day(0, 90, 10)]])
    func noHistoryIsOnePointAndNoChange(days: [PortfolioDay]) {
        let one = graph(days, now: 100, priceDay: today, period: .month)
        #expect(one.points == [.init(day: today, value: 100, withoutPrices: 100, basis: 100)])
        #expect(one.periods == [] && one.period == .all)
        #expect(change(one) == .init(prices: 0, cards: 0, share: 0))
        #expect(change(graph(days, now: 0, priceDay: today)).share == nil)
    }
}

struct GraphPeriods {
    /// How long ago the first day was, and what there is to choose then.
    @Test(arguments: [
        (1, []), (7, []), (8, [ValuePeriod.week, .all]), (31, [.week, .all]), (32, [.week, .month, .all]),
        (365, [.week, .month, .all]), (366, [.week, .month, .year, .all]),
    ])
    func onlyThoseShorterThanTheHistory(first: Int, periods: [ValuePeriod]) {
        #expect(graph([day(first, 100)], now: 100).periods == periods)
    }

    @Test func allIsShownWhenTheChosenOneCannotBe() {
        let short = graph([day(8, 100)], now: 100, period: .year)
        #expect(short.period == .all && short.points.first?.day == ago(8))
        #expect(graph([day(8, 100)], now: 100, period: .week).period == .week)
        #expect(graph([day(366, 100)], now: 100, period: .year).period == .year)
    }

    private let gaps = [day(40, 100), day(10, 200, 50)]

    @Test func aMissingDayIsNotZero() {
        let graph = graph(gaps, now: 200, priceDay: ago(10))
        #expect(graph.points.map(\.day) == [ago(40), ago(10), today])
        #expect(graph.points.map(\.value) == [100, 200, 200])
        #expect(amounts(graph) == [50, 50])
    }

    @Test func aPeriodThatBeginsInAGapBeginsWithTheValueBeforeIt() {
        let month = graph(gaps, now: 200, priceDay: ago(10), period: .month)
        #expect(month.points.map(\.day) == [ago(31), ago(10), today])
        #expect(month.points.map(\.value) == [100, 200, 200])
        #expect(amounts(month) == [50, 50])
        let week = graph(gaps, now: 200, priceDay: ago(10), period: .week)
        #expect(week.points.map(\.day) == [ago(7), today])
        #expect(week.points.map(\.value) == [200, 200])
        #expect(amounts(week) == [0, 0])
    }

    @Test func aPeriodCountsOnlyWhatHappenedInIt() {
        let week = graph([day(9, 100), day(7, 300, 100), day(1, 330, 30)], now: 330, priceDay: ago(1), period: .week)
        #expect(week.points.first == .init(day: ago(7), value: 300, withoutPrices: 300, basis: 300))
        #expect(change(week) == .init(prices: 30, cards: 0, share: 0.1))
    }
}

struct GraphChanges {
    @Test func theShareIsOfWhatWasThereAndWhatCameIn() {
        let graph = graph([day(2, 100), day(1, 150, 50)], now: 1150, priceDay: ago(1))
        #expect(change(graph) == .init(prices: 50, cards: 1000, share: 50.0 / 1100))
    }

    @Test func startingAtZeroStillHasAShare() {
        let graph = graph([day(2, 0), day(1, 1000, 0)], now: 1100, priceDay: today)
        #expect(change(graph) == .init(prices: 100, cards: 1000, share: 0.1))
    }

    @Test func nothingAllAlongHasNoShare() {
        #expect(change(graph([day(2, 0), day(1, 0, 0)], now: 0)) == .init(prices: 0, cards: 0, share: nil))
    }

    @Test func everythingSold() {
        let graph = graph([day(2, 500), day(1, 600, 100)], now: 0, priceDay: ago(1))
        #expect(change(graph) == .init(prices: 100, cards: -600, share: 0.2))
    }

    @Test func cardsThatRoseAndWereTradedAwayStillAddUp() {
        let graph = graph([day(2, 100), day(1, 1000, 900)], now: 50, priceDay: ago(1))
        #expect(graph.points.last?.withoutPrices == -850)
        #expect(change(graph) == .init(prices: 900, cards: -950, share: 9))
    }

    @Test func theAmountsAddUpAndTheShareIsNeverBelowAllThereWas() {
        var state: UInt64 = 34
        func random(_ range: ClosedRange<Int>) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Int((state >> 33) % UInt64(range.count))
        }
        for _ in 0..<500 {
            // Values are never below zero, and what prices did can be anything.
            let days = (1...random(1...12)).reversed().map { day($0, max(random(-300...1000), 0), random(-800...800)) }
            let graph = graph(days, now: max(random(-300...1000), 0), priceDay: random(0...1) == 0 ? ago(1) : today) { _ in random(0...200) }
            for point in graph.points {
                let change = graph.change(to: point)
                #expect(change.prices + change.cards == point.value - graph.points[0].value)
                guard let share = change.share else { continue }
                #expect(share >= -1)
                #expect(share.sign == .minus ? change.prices < 0 : change.prices >= 0)
            }
        }
    }
}

struct GraphDrawing {
    @Test func fewPointsAreAllDrawn() {
        let graph = graph((1...9).reversed().map { day($0, $0 * 10) }, now: 5)
        #expect(graph.drawn() == graph.points)
    }

    @Test func yearsAreDrawnWithFewPointsAndEveryHighAndLow() {
        let days = (1...1999).reversed().map { day($0, $0 == 1234 ? 5000 : $0 == 777 ? 1 : 1000 + $0 % 7) }
        let graph = graph(days, now: 1003), drawn = graph.drawn()
        #expect(graph.points.count == 2000)
        #expect(drawn.count <= 240 && drawn.count > 100)
        #expect(zip(drawn, drawn.dropFirst()).allSatisfy { $0.day < $1.day })
        #expect(drawn.first == graph.points.first && drawn.last == graph.points.last)
        #expect(drawn.map(\.value).max() == 5000 && drawn.map(\.value).min() == 1)
    }

    /// Where the finger is, in days before today, and the day whose point that is.
    @Test(arguments: [(400.0, 20), (20, 20), (16, 20), (14, 10), (10, 10), (6, 10), (4, 0), (-100, 0)])
    func theClosestPoint(finger: Double, closest: Int) {
        let graph = graph([day(20, 100), day(10, 200)], now: 300)
        #expect(graph.point(closestTo: Double(today.number) - finger).day == ago(closest))
    }
}
