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
        // The server works the days' values out from the prices: asked for before them, the phone seldom has newer prices than days.
        let values: [any Feed] = portfolio.map { [ValueFeed(portfolio: $0)] } ?? []
        // Then the prices: they are what a trade needs. English is all there before the other languages begin.
        var feeds = values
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
        var failures = [try await failure { try await server.renewIfOld() }]
        if let portfolio { failures.append(try await failure { try await exchange(portfolio) }) }
        if scope == .everything {
            for feed in feeds { failures.append(try await failure { try await fetch(feed) }) }
        }
        if let first = failures.compactMap(\.self).first { throw first }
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
                guard feed.missing() else { throw error }
                more = false
            }
            // Something was changed here meanwhile: it isn't kept back by 25,000 cards or years of days. Everything else that was asked for waits.
            if asked, let portfolio {
                asked = false
                if wanted == .portfolio {
                    wanted = nil
                    try await exchange(portfolio)
                } else if try await portfolio.isBehind() {
                    try await exchange(portfolio)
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
