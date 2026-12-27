import Foundation

/// Stored prices are read at once, also offline; `refresh` asks the source for newer ones.
public actor PriceStore {
    private let database: PortfolioDatabase
    private let source: any PriceSource
    private var running: [String: Task<CardPrices, any Error>] = [:]

    public init(database: PortfolioDatabase, source: any PriceSource = TCGdexPriceSource()) {
        self.database = database
        self.source = source
    }

    public nonisolated func stored(_ cardID: String) -> CardPrices? {
        stored([cardID])[cardID]
    }

    public nonisolated func stored(_ cardIDs: [String]) -> [String: CardPrices] {
        ((try? database.prices(cardIDs)) ?? [:]).mapValues(\.prices)
    }

    /// The stored prices if the card was asked about less than `age` seconds ago, else fetched ones.
    /// A failure leaves the stored prices as they are.
    @discardableResult
    public func refresh(_ cardID: String, olderThan age: TimeInterval) async throws -> CardPrices {
        if let fresh = fresh(cardID, age) { return fresh }
        return try await fetch(cardID)
    }

    /// Refreshes many cards, at most 4 at once, stopping early when offline.
    /// `onUpdate` gets each card that was fetched.
    public func refresh(_ cardIDs: [String], olderThan age: TimeInterval,
                        onUpdate: @escaping @Sendable (CardPrices) async -> Void = { _ in }) async {
        var seen = Set<String>()
        var waiting = cardIDs.filter { seen.insert($0).inserted && fresh($0, age) == nil }.makeIterator()
        await withTaskGroup(of: Result<CardPrices, any Error>.self) { group in
            func startNext() {
                guard !Task.isCancelled, let id = waiting.next() else { return }
                group.addTask {
                    do { return .success(try await self.fetch(id)) } catch { return .failure(error) }
                }
            }
            for _ in 0..<4 { startNext() }
            var timeouts = 0
            var offline = false
            for await result in group {
                switch result {
                case .success(let prices):
                    timeouts = 0
                    await onUpdate(prices)
                case .failure(let error):
                    let code = (error as? URLError)?.code
                    if code == .timedOut { timeouts += 1 }
                    if timeouts >= 4 || code.map(Self.offlineCodes.contains) == true { offline = true }
                }
                if !offline { startNext() }
            }
        }
    }

    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
        .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff,
    ]

    private func fresh(_ cardID: String, _ age: TimeInterval) -> CardPrices? {
        guard let stored = try? database.prices([cardID])[cardID],
              abs(stored.checkedAt.timeIntervalSinceNow) < age else { return nil }
        return stored.prices
    }

    /// One running request per card, shared by everyone who asks.
    private func fetch(_ cardID: String) async throws -> CardPrices {
        if let task = running[cardID] { return try await task.value }
        let task = Task { [source, database] in
            let prices = try await source.prices(for: cardID)
            return try database.store(CardPrices(cardID: cardID, fetchedAt: Date(), prices: prices))
        }
        running[cardID] = task
        defer { running[cardID] = nil }
        return try await task.value
    }
}
