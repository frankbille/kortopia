import Foundation

/// Sends what was done here, and fetches what is new. One run at a time; asked for more meanwhile, it goes on when it is done.
///
/// Every step is saved with how far it came, so it can be stopped at any point: the next run goes on from there.
public actor SyncEngine {
    public enum Scope: Sendable {
        /// Only the portfolio: after a change.
        case portfolio
        /// Everything: when the app is opened.
        case everything
    }

    private let server: ServerConnection
    private let portfolio: PortfolioDatabase?
    private let catalog: Catalog
    private let feeds: [any Feed]
    private let came: (@Sendable (SyncedData) async -> Void)?
    private let changed: @Sendable (SyncedData) async -> Void
    private var wanted: Scope?
    /// Something was asked for during this run: there may be a change to send.
    private var asked = false
    private var running: Task<Void, any Error>?
    private var ratesRunning: Task<Void, any Error>?
    private var stopped = false
    /// The server said that it has no prices for graded cards. It is asked again with everything else, and not after each change.
    private var lacksGradedPrices = false
    /// The days were asked for without the prices for graded cards, as there were no exchange rates yet.
    private var lacksRates = false
    /// What went wrong with those prices after a change that was sent in the middle of something else, which goes on.
    private var late: (any Error)?

    /// - Parameters:
    ///   - portfolio: nil if it can't be opened. The rest is fetched all the same.
    ///   - fingerprints: nil: none are fetched.
    ///   - came: a page of cards or fingerprints has been saved, to show how far it has come.
    ///   - changed: something of this kind is different on the phone now, or all of it has come for the first time.
    public init(server: ServerConnection, portfolio: PortfolioDatabase?, catalog: Catalog, fingerprints: FingerprintStore? = nil,
                came: (@Sendable (SyncedData) async -> Void)? = nil, changed: @escaping @Sendable (SyncedData) async -> Void) {
        self.server = server
        self.portfolio = portfolio
        self.catalog = catalog
        self.came = came
        self.changed = changed
        // The prices first: they are what a trade needs. English is all there before the other languages begin.
        var feeds: [any Feed] = []
        for languages in [CardLanguage.first, CardLanguage.others] {
            feeds += [PriceFeed(catalog: catalog, languages: languages), CardFeed(catalog: catalog, languages: languages)]
            if let fingerprints { feeds += languages.map { FingerprintFeed(store: fingerprints, language: $0) } }
        }
        self.feeds = feeds
    }

    /// Returns when all that was asked for is done. Throws a `ServerError`, or what the phone's own storage says.
    public func sync(_ scope: Scope) async throws {
        guard !stopped else { throw CancellationError() }
        if wanted != .everything { wanted = scope }
        asked = true
        // Beside the rest and never in its way: neither a change nor the prices wait for a server that is slow with the rates.
        if scope == .everything, ratesRunning == nil {
            ratesRunning = Task {
                defer { ratesRunning = nil }
                try await fetchRates()
            }
        }
        // Also when they are done before the rest: how it went is still to be told.
        let rates = scope == .everything ? ratesRunning : nil
        if running == nil {
            running = Task {
                defer { running = nil }
                while let scope = wanted {
                    (wanted, asked) = (nil, false)
                    try await run(scope)
                }
            }
        }
        try await running?.value
        try await rates?.value
    }

    /// For good, before the user is signed out.
    public func stop() {
        stopped = true
        wanted = nil
        running?.cancel()
        ratesRunning?.cancel()
    }

    private func run(_ scope: Scope) async throws {
        late = nil
        var failures = [try await failure { try await server.renewIfOld() }]
        if let portfolio {
            failures.append(try await failure { try await exchange(portfolio) })
            if scope == .everything {
                // The server works the days' values out from the prices: asked for before them, the phone seldom has newer prices than days.
                failures += try await fetchValues(portfolio)
            } else if !lacksGradedPrices {
                // A card that was added, or graded, may have a price for its grade.
                failures.append(try await failure { try await fetch(GradedPriceFeed(portfolio: portfolio)) })
            }
        }
        if scope == .everything {
            for feed in feeds { failures.append(try await failure { try await fetch(feed) }) }
            // The first rates may have come only now. Until the days are asked for again, graded copies would count in the value now and not in them.
            if let portfolio, lacksRates, try await catalog.ratesAndTag().rates != nil { failures += try await fetchValues(portfolio) }
        }
        if let first = (failures + [late]).compactMap(\.self).first { throw first }
    }

    /// Something wrong with one kind of data doesn't keep the others back: it is returned. No connection and an ended session are thrown.
    private func failure(_ work: () async throws -> Void) async throws -> (any Error)? {
        do {
            try await work()
            return nil
        } catch let error where error is CancellationError || [.noAnswer, .signedOut].contains(error as? ServerError) {
            throw error
        } catch {
            return error
        }
    }

    private func exchange(_ portfolio: PortfolioDatabase) async throws {
        let first = try !portfolio.isComplete()
        var different = false
        // What was saved before something went wrong is shown too.
        let failed = await error { try await exchange(portfolio, &different) }
        if different || first && failed == nil { await changed(.portfolio) }
        if let failed { throw failed }
    }

    private func error(_ work: () async throws -> Void) async -> (any Error)? {
        do {
            try await work()
            return nil
        } catch {
            return error
        }
    }

    private func exchange(_ portfolio: PortfolioDatabase, _ different: inout Bool) async throws {
        var restarted = false
        var refusal: ServerError?
        var more = true
        while more {
            try Task.checkCancellation()
            let request = try await portfolio.nextRequest(gradings: refusal == nil)
            let answer: PortfolioAnswer
            do {
                answer = try await server.post("/portfolio/sync", request)
            } catch ServerError.startOver where request.cursor != nil && !restarted {
                restarted = true
                try await portfolio.startOver()
                continue
            } catch let error as ServerError where error.isBadRequest && refusal == nil && request.changes.contains(where: { $0.grading != nil }) {
                // It may have become a server from before the gradings, which refuses all of a request with one in it. Its answer without them says so.
                refusal = error
                continue
            }
            try Self.check(answer.cursor, answer.more, after: request.cursor)
            if try await portfolio.save(answer, to: request) { different = true }
            let behind = try await portfolio.isBehind(gradings: refusal == nil)
            more = answer.more || behind
        }
        // It takes gradings after all, and refused something else. They are still in the queue.
        if let refusal, try await portfolio.takesGradings() { throw refusal }
    }

    /// The prices for graded cards, and the value of each day, which counts with them. They are shown at the same moment: the value now follows the
    /// first and the graph, which ends with it, the second.
    private func fetchValues(_ portfolio: PortfolioDatabase) async throws -> [(any Error)?] {
        var failures: [(any Error)?] = []
        var prices = false, days = false
        lacksGradedPrices = false
        let failed = await error {
            failures.append(try await failure { try await fetch(GradedPriceFeed(portfolio: portfolio), &prices) })
            let first = try await portfolio.needsRateHistory()
            if first { failures.append(try await failure { if try await fetchRateHistory() { days = true } }) }
            lacksRates = try await catalog.ratesAndTag().rates == nil
            let values = ValueFeed(portfolio: portfolio, graded: !lacksRates)
            failures.append(try await failure { try await fetch(values, &days) })
            // On a phone that is new, only the days say that there ever were any.
            if !first, try await portfolio.needsRateHistory() { failures.append(try await failure { if try await fetchRateHistory() { days = true } }) }
        }
        if prices { await changed(.gradedPrices) }
        if days { await changed(.values) }
        if let failed { throw failed }
        return failures
    }

    /// The exchange rates of earlier days, from the newest one that is here: only that one can have been corrected. Whether anything became different.
    private func fetchRateHistory() async throws -> Bool {
        struct Answer: Decodable { var days: [Lossy] }
        /// A day that can't be read is left out, not the rest with it.
        struct Lossy: Decodable {
            let rates: ExchangeRates?
            init(from decoder: any Decoder) throws { rates = try? ExchangeRates(from: decoder) }
        }
        let newest = try await catalog.newestRateDay()
        do {
            let answer: Answer = try await server.get("/rates/history", query: newest.map { [URLQueryItem(name: "from", value: $0.text)] } ?? [])
            return try await catalog.save(answer.days.compactMap(\.rates))
        } catch ServerError.refused(404, _) {
            return false
        }
    }

    /// One small answer, so not a `Feed`.
    private func fetchRates() async throws {
        let saved = try await catalog.ratesAndTag()
        var different = false
        do {
            if let answer = try await server.answer("/rates", unless: saved.tag) {
                different = try await catalog.save(ServerClient.decode(answer.data), tag: answer.tag)
            }
        } catch ServerError.refused(404, _) {
            // The server has none, or is from before it had any. What the phone has is kept.
        }
        if different { await changed(.rates) }
    }

    private func fetch(_ feed: some Feed) async throws {
        var different = false
        let failed = await error { try await fetch(feed, &different) }
        if different { await changed(feed.data) }
        if let failed { throw failed }
    }

    private func fetch(_ feed: some Feed, _ different: inout Bool) async throws {
        var restarted = false
        var more = true
        while more {
            try Task.checkCancellation()
            let cursor = try await feed.cursor()
            do {
                let page = try await page(of: feed, cursor)
                try Self.check(page.cursor, page.more, after: cursor)
                if try await feed.save(page) { different = true }
                more = page.more
                if feed.data == .cards || feed.data == .fingerprints { await came?(feed.data) }
            } catch ServerError.startOver where cursor != nil && !restarted {
                restarted = true
                try await feed.startOver()
            } catch let error as ServerError where error == .refused(status: 404, code: "not_found") {
                guard let changed = try await feed.missing() else { throw error }
                if changed { different = true }
                if feed.data == .gradedPrices { lacksGradedPrices = true }
                more = false
            }
            // Something was changed here meanwhile: it isn't kept back by 25,000 cards or years of days. Everything else that was asked for waits.
            if asked, let portfolio {
                asked = false
                var exchanged = true
                if wanted == .portfolio {
                    wanted = nil
                    try await exchange(portfolio)
                } else if try await portfolio.isBehind() {
                    try await exchange(portfolio)
                } else {
                    exchanged = false
                }
                // Then the prices for the grades of what is new, as after every exchange.
                if exchanged, !lacksGradedPrices {
                    if feed.data == .gradedPrices {
                        more = true
                    } else if let error = try await failure({ try await fetch(GradedPriceFeed(portfolio: portfolio)) }) {
                        late = error
                    }
                }
            }
        }
    }

    private func page<F: Feed>(of feed: F, _ cursor: String?) async throws -> F.Page {
        try await server.get(feed.path, query: feed.query + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []))
    }

    /// A server that never gets further would keep the phone busy for ever.
    private static func check(_ cursor: String, _ more: Bool, after before: String?) throws {
        if more, cursor == before { throw ServerError.unreadable }
    }
}

private extension ServerError {
    var isBadRequest: Bool { if case .refused(status: 400, _) = self { true } else { false } }
}
