import Foundation
import KortopiaKit

/// How far back the graph of the portfolio's value goes.
enum ValuePeriod: String, CaseIterable {
    case week, month, year, all

    /// The day whose value the change is counted from. Nil: the first there is.
    func start(before today: Day) -> Day? {
        switch self {
        case .week: today.before(.day, 7)
        case .month: today.before(.month)
        case .year: today.before(.year)
        case .all: nil
        }
    }
}

/// The portfolio's value over a period, day by day, with what prices did and what cards did kept apart. The last point is the value now.
///
/// The days before today are the server's, and the value now is the app's own. They fit together by one rule: **what isn't known to come from prices
/// comes from cards**, as the server counts too. See "The value over time" in `docs/ARCHITECTURE.md`.
struct ValueGraph: Equatable {
    struct Point: Equatable {
        let day: Day
        /// In cents.
        let value: Int
        /// What it would be if no price had moved since the first point: the value then, and the cards that came and went.
        let withoutPrices: Int
        /// The value at the first point and everything that came in since: what the percent is of.
        let basis: Int
    }

    /// From the first point to another. The two amounts are the whole change.
    struct Change: Equatable {
        /// In cents.
        let prices: Int, cards: Int
        /// What prices did, as a part of everything that was there at the start or came in since. Nil: there was nothing.
        let share: Double?
    }

    /// Oldest first. There is always one, the value now.
    let points: [Point]
    /// The value now as the rest of the app has it, in cents, which aren't always whole: see `CopyPrice.price`.
    let now: Double
    /// Who the prices for a grade come from that are in the value of a day here, also of one before they were gone.
    var sources: Set<String> = []
    /// The period that is shown: all, when what the user chose is longer than there are days for.
    let period: ValuePeriod
    /// Those that show something different from each other. Empty when there is nothing to choose.
    let periods: [ValuePeriod]

    /// - Parameters:
    ///   - now: what the portfolio is worth with the prices on the phone, in cents.
    ///   - priceDay: the day of those prices. Nil: not known.
    ///   - byRates: what the exchange rates alone have done since a day to what was worth something in another currency, in cents. It counts as prices.
    ///   - newCards: what the copies added after a day are worth now, in cents.
    init(_ days: [PortfolioDay], now exactly: Double, priceDay: Day?, today: Day, period chosen: ValuePeriod, byRates: (PortfolioDay) -> Int = { _ in 0 },
         newCards: (Day) -> Int) {
        self.now = exactly
        let now = Int(exactly.rounded())
        // A day with newer prices than the phone has would be a step up and down again before the value now.
        let known = priceDay.map { last in days.filter { $0.day <= last } } ?? days
        let last = known.last
        // A phone whose clock is behind has days from tomorrow.
        let today = max(today, last?.day ?? today)

        var steps = known.filter { $0.day < today }.map { ($0.day, value: $0.value, prices: $0.fromPrices ?? 0) }
        if let last, !steps.isEmpty {
            let prices = if last.day == today { (last.fromPrices ?? 0) + byRates(last) }
                // The prices are newer than the days. What the phone can tell is which copies are new, but not which are gone.
                // It doesn't last: `SyncModel.behind` asks for the days again.
                else if let priceDay, priceDay > last.day { now - last.value - newCards(last.day) }
                else { byRates(last) }
            steps.append((today, now, prices))
        } else {
            steps = [(today, now, 0)]
        }

        let first = steps[0].0
        let useful = ValuePeriod.allCases.filter { $0.start(before: today).map { first < $0 } ?? true }
        periods = useful.count > 1 ? useful : []
        period = useful.contains(chosen) ? chosen : .all
        let start = period.start(before: today) ?? first
        let begin = steps.lastIndex { $0.0 <= start } ?? 0

        // The value of a day that is missing is the last one before it.
        var points = [Point(day: max(steps[begin].0, start), value: steps[begin].value, withoutPrices: steps[begin].value, basis: steps[begin].value)]
        points.reserveCapacity(steps.count - begin)
        for step in steps[(begin + 1)...] {
            let before = points.last!, cards = step.value - before.value - step.prices
            points.append(Point(day: step.0, value: step.value, withoutPrices: before.withoutPrices + cards, basis: before.basis + max(cards, 0)))
        }
        self.points = points
    }

    /// The value at a point in euro. At the last one it is the total beside the graph, to the last decimal in any currency.
    func euro(at point: Point) -> Double { (point == points.last ? now : Double(point.value)) / 100 }

    /// From the first point to this one.
    func change(to point: Point) -> Change {
        let prices = point.value - point.withoutPrices
        return Change(prices: prices, cards: point.withoutPrices - points[0].value, share: point.basis > 0 ? Double(prices) / Double(point.basis) : nil)
    }

    /// The point of a day, or else the one closest to it.
    func point(closestTo day: Double) -> Point {
        points.min { abs(Double($0.day.number) - day) < abs(Double($1.day.number) - day) }!
    }

    /// Few enough points to draw years quickly, with every high and low still there.
    func drawn(most: Int = 240) -> [Point] {
        guard points.count > most else { return points }
        let size = (points.count * 2 + most - 1) / most
        var drawn = [points[0]]
        for start in stride(from: 1, to: points.count - 1, by: size) {
            let part = start..<min(start + size, points.count - 1)
            let low = part.min { points[$0].value < points[$1].value }!, high = part.max { points[$0].value < points[$1].value }!
            drawn.append(points[min(low, high)])
            if low != high { drawn.append(points[max(low, high)]) }
        }
        return drawn + [points.last!]
    }
}
