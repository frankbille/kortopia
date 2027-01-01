import Foundation
import KortopiaKit
import Observation

/// The server's value for each day, as far as it is on the phone, and the graph that is made of it.
@Observable
final class ValueHistory {
    /// As the server has them, each amount in the currency it came in.
    private(set) var days: [PortfolioDay] = []
    /// For the currencies in `days`.
    private(set) var rates = RateHistory()
    /// In Central Europe, as the server's days.
    private(set) var today: Day
    @ObservationIgnored private var loaded = false
    /// What was made last of `days` and these rates: the screen asks for it each time a price or a card changes.
    @ObservationIgnored private var converted: (rates: RateHistory, euro: [PortfolioDay])?
    @ObservationIgnored private let database: PortfolioDatabase?
    @ObservationIgnored private let catalog: Catalog?
    @ObservationIgnored private let clock: () -> Date

    /// - Parameter catalog: has the exchange rates. Without them, only days that are all in euro can be shown.
    init(database: PortfolioDatabase?, catalog: Catalog? = nil, clock: @escaping () -> Date = { Date() }) {
        (self.database, self.catalog) = (database, catalog)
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
        guard let days = try? database?.days() else { return }
        show(days, catalog?.rateHistory(of: Self.currencies(days)))
    }

    /// In the background: when the app has started, and after a sync.
    func reload() async {
        look()
        guard let database else { return }
        let catalog = catalog
        let read = await Task.detached(priority: .utility) { () -> ([PortfolioDay], RateHistory?)? in
            guard let days = try? await database.currentDays() else { return nil }
            return (days, await catalog?.currentRateHistory(of: Self.currencies(days)))
        }.value
        if let read { show(read.0, read.1) }
    }

    /// The phone has newer prices than days: the server works the days out a moment after it got the prices.
    func isBehind(_ priceDay: Day?) -> Bool { days.last.map { last in priceDay.map { last.day < $0 } ?? false } ?? false }

    private nonisolated static func currencies(_ days: [PortfolioDay]) -> Set<String> {
        days.reduce(into: []) { found, day in for part in day.graded { found.insert(part.currency) } }
    }

    private func show(_ days: [PortfolioDay], _ rates: RateHistory?) {
        loaded = true
        converted = nil
        if days != self.days { self.days = days }
        if let rates, rates != self.rates { self.rates = rates }
    }

    private func inEuro(_ rates: RateHistory) -> [PortfolioDay] {
        if let converted, converted.rates == rates { return converted.euro }
        let euro = PortfolioDay.inEuro(days, rates)
        converted = (rates, euro)
        return euro
    }

    /// - Parameter totals: of the whole portfolio, which the screen has added up already.
    func graph(of portfolio: Portfolio, _ totals: Portfolio.Totals, period: ValuePeriod) -> ValueGraph {
        // Until the first prices have all come, the value now is too low for a graph to end with.
        let known = portfolio.prices.complete ? days : [], rates = rates.with(portfolio.rates())
        let days = known.isEmpty ? [] : inEuro(rates)
        var graph = ValueGraph(days, now: totals.value * 100, priceDay: portfolio.prices.day, today: today, period: period,
                          byRates: { shown in known.first { $0.day == shown.day }?.movedByRates(rates, until: max(self.today, shown.day)) ?? 0 }) {
            portfolio.worth(addedAfter: $0)
        }
        // A day that couldn't be made euro isn't drawn.
        let drawn = Set(graph.points.map(\.day))
        graph.sources = known.reduce(into: totals.sources) { found, day in
            for part in day.graded where part.value != 0 && drawn.contains(day.day) { found.insert(part.source) }
        }
        return graph
    }
}
