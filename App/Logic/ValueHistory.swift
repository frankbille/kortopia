import Foundation
import KortopiaKit
import Observation

/// The server's value for each day, as far as it is on the phone, and the graph that is made of it.
@Observable
final class ValueHistory {
    private(set) var days: [PortfolioDay] = []
    /// In Central Europe, as the server's days.
    private(set) var today: Day
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private let database: PortfolioDatabase?
    @ObservationIgnored private let clock: () -> Date

    init(database: PortfolioDatabase?, clock: @escaping () -> Date = { Date() }) {
        self.database = database
        self.clock = clock
        today = Day(clock())
    }

    /// The day may have become another one while the app was away.
    func look() {
        let now = Day(clock())
        if now != today { today = now }
    }

    /// At once, for a screen that opens before they have been read in the background.
    func load() {
        look()
        guard !loaded else { return }
        show(try? database?.days())
    }

    /// In the background: when the app has started, and after a sync.
    func reload() async {
        look()
        guard let database else { return }
        show(await Task.detached(priority: .utility) { try? await database.currentDays() }.value)
    }

    /// The phone has newer prices than days: the server works the days out a moment after it got the prices.
    func isBehind(_ priceDay: Day?) -> Bool { days.last.map { last in priceDay.map { last.day < $0 } ?? false } ?? false }

    private func show(_ read: [PortfolioDay]?) {
        guard let read else { return }
        loaded = true
        if read != days { days = read }
    }

    /// - Parameter totals: of the whole portfolio, which the screen has added up already.
    func graph(of portfolio: Portfolio, _ totals: Portfolio.Totals, period: ValuePeriod) -> ValueGraph {
        // Until the first prices have all come, the value now is too low for a graph to end with.
        let known = portfolio.prices.complete ? days : []
        return ValueGraph(known, now: Int((totals.value * 100).rounded()), priceDay: portfolio.prices.day, today: today, period: period) {
            portfolio.worth(addedAfter: $0)
        }
    }
}
