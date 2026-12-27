import Foundation
import Testing
@testable import KortopiaKit

@Suite struct PriceDecodingTests {
    func decode(_ name: String) throws -> [VersionPrice] {
        try TCGdexPriceSource.decode(fixture("\(name).json"))
    }

    @Test func swapsTheBallPricesBack() throws {
        let prices = try decode("swapped-balls")
        #expect(prices.map(\.version) == ["normal", "reverse", "reverse-pokeball", "reverse-masterball"])
        #expect(prices[1] == VersionPrice(version: "reverse", eur: 0.13, eurLow: 0.02, usd: 0.22))
        #expect(prices[2] == VersionPrice(version: "reverse-pokeball", eur: 0.63, eurLow: 0.05, usd: 0.37))
        #expect(prices[3] == VersionPrice(version: "reverse-masterball", eur: 10.19, eurLow: 4.5, usd: 14.5))
    }

    @Test func promoWithZeroAndNullFields() throws {
        #expect(try decode("svp-001") == [VersionPrice(version: "holo", eur: 3.97, eurLow: 2, usd: 10.71)])
    }

    @Test func versionKeysAndDuplicates() throws {
        #expect(try decode("sve-001") == [
            VersionPrice(version: "normal", eur: 0.02, eurLow: 0.02),
            VersionPrice(version: "reverse-cosmos", eur: 0.39, eurLow: 0.02),
            VersionPrice(version: "reverse-pokeball", eur: 0.27, eurLow: 0.02, usd: 0.46),
        ])
    }

    @Test func oneBadFieldLosesNothingElse() throws {
        let json = """
        {"id": "x", "variants_detailed": [7,
          {"type": "normal", "stamp": "odd", "pricing": {"cardmarket": {"trend": "?", "avg30": 2, "low": null}, "tcgplayer": 3}},
          {"type": "holo", "size": "jumbo", "pricing": {"cardmarket": {"trend": 9}}},
          {"type": "holo", "stamp": ["30th-anniversary", "set logo"], "pricing": {"cardmarket": {"trend": 5}}}]}
        """
        #expect(try TCGdexPriceSource.decode(Data(json.utf8)) == [
            VersionPrice(version: "normal", eur: 2), VersionPrice(version: "holo-set-logo", eur: 5),
        ])
        #expect(throws: (any Error).self) { try TCGdexPriceSource.decode(Data("{}".utf8)) }
    }

    @Test func pricesForTheCardAsAWholeCountForThePlainVersions() throws {
        let json = """
        {"id": "sv01-198", "variants_detailed": [{"type": "reverse"}, {"type": "normal"}, {"type": "holo"}, {"type": "reverse", "foil": "cosmos"}],
         "pricing": {"cardmarket": {"trend": 0.02, "low": 0.02, "trend-holo": 0.22, "low-holo": 0.03},
                     "tcgplayer": {"normal": {"marketPrice": 0.11}, "reverse-holofoil": {"marketPrice": 0.27}}}}
        """
        #expect(try TCGdexPriceSource.decode(Data(json.utf8)) == [
            VersionPrice(version: "reverse", eur: 0.22, eurLow: 0.03, usd: 0.27),
            VersionPrice(version: "normal", eur: 0.02, eurLow: 0.02, usd: 0.11),
        ])
    }

    @Test func request() async throws {
        let server = FakeServer { _ in (200, Data(#"{"id":"x"}"#.utf8)) }
        let source = TCGdexPriceSource(transport: server.transport)
        #expect(try await source.prices(for: "en/exu-?") == [])
        let request = try #require(server.requests.first)
        #expect(request.url?.absoluteString == "https://api.tcgdex.net/v2/en/cards/exu-%3F")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "card-collection-app")
        #expect(request.timeoutInterval == 10)
    }

    /// The Unown collection has cards called "!" and "%3F": the second is the source's own id, so it is encoded once more.
    @Test(arguments: [("en/exu-%3F", "exu-%253F"), ("en/exu-!", "exu-!")])
    func requestForOddIDs(cardID: String, path: String) async throws {
        let server = FakeServer { _ in (200, Data(#"{"id":"x"}"#.utf8)) }
        _ = try await TCGdexPriceSource(transport: server.transport).prices(for: cardID)
        #expect(server.requests.first?.url?.absoluteString == "https://api.tcgdex.net/v2/en/cards/\(path)")
    }

    @Test func valueUsesTrendThenLowAndNeverDollars() {
        let prices = CardPrices(cardID: "en/x", fetchedAt: .now, prices: [
            VersionPrice(version: "normal", eur: 2, eurLow: 1, usd: 9),
            VersionPrice(version: "reverse", eurLow: 1),
            VersionPrice(version: "holo", usd: 9),
        ])
        #expect(prices.value(for: "normal") == 2)
        #expect(prices.value(for: "reverse") == 1)
        #expect(prices.value(for: "holo") == nil && prices.usdValue(for: "holo") == 9)
        #expect(prices.value(for: "") == nil)
    }
}

@Suite struct PriceStoreTests {
    let database = try! PortfolioDatabase.inMemory()

    static let priced = Data(#"{"id":"x","variants_detailed":[{"type":"normal","pricing":{"cardmarket":{"trend":1}}}]}"#.utf8)
    static let unpriced = Data(#"{"id":"x"}"#.utf8)

    func store(_ server: FakeServer) -> PriceStore {
        PriceStore(database: database, source: TCGdexPriceSource(transport: server.transport))
    }

    @Test func storesAndOnlyAsksWhenOld() async throws {
        let server = FakeServer { _ in (200, Self.priced) }
        let store = store(server)
        #expect(store.stored("en/a") == nil)
        let prices = try await store.refresh("en/a", olderThan: 60)
        #expect(prices.value(for: "normal") == 1)
        #expect(try await store.refresh("en/a", olderThan: 60) == prices)
        #expect(server.requests.count == 1)
        #expect(store.stored(["en/a", "en/b"]) == ["en/a": prices])
        try await store.refresh("en/a", olderThan: 0)
        #expect(server.requests.count == 2)
    }

    @Test func survivesReopening() async throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        let server = FakeServer { _ in (200, Self.priced) }
        let source = TCGdexPriceSource(transport: server.transport)
        let prices = try await PriceStore(database: PortfolioDatabase(url: url), source: source)
            .refresh("en/a", olderThan: 60)
        #expect(try PriceStore(database: PortfolioDatabase(url: url), source: source).stored("en/a") == prices)
    }

    @Test(arguments: [404, 500]) func aFailureKeepsTheStoredPrice(status: Int) async throws {
        let first = try await store(FakeServer { _ in (200, Self.priced) }).refresh("en/a", olderThan: 0)
        let failing = store(FakeServer { _ in (status, Data()) })
        await #expect(throws: HTTPError(status: status)) { try await failing.refresh("en/a", olderThan: 0) }
        #expect(failing.stored("en/a") == first)
    }

    @Test func anAnswerWithoutPricesIsStoredButReplacesNone() async throws {
        let empty = FakeServer { _ in (200, Self.unpriced) }
        try await store(empty).refresh("en/new", olderThan: 60)
        try await store(empty).refresh("en/new", olderThan: 60)
        #expect(empty.requests.count == 1)
        #expect(store(empty).stored("en/new")?.prices == [])

        let first = try await store(FakeServer { _ in (200, Self.priced) }).refresh("en/a", olderThan: 0)
        #expect(try await store(empty).refresh("en/a", olderThan: 0) == first)
        #expect(try await store(empty).refresh("en/a", olderThan: 60) == first)
        #expect(empty.requests.count == 2)
    }

    @Test func oneRequestPerCardAndFourAtOnce() async throws {
        let server = FakeServer(delay: .milliseconds(20)) { _ in (200, Self.priced) }
        let store = store(server)
        async let a = store.refresh("en/a", olderThan: 60)
        async let b = store.refresh("en/a", olderThan: 60)
        #expect(try await a == b)
        #expect(server.requests.count == 1)

        let updated = Updates()
        let ids = (0..<20).map { "en/c\($0)" }
        await store.refresh(ids + ids + ["en/a"], olderThan: 60) { await updated.add($0.cardID) }
        #expect(server.requests.count == 21)
        #expect(server.mostActive == 4)
        #expect(await updated.ids.sorted() == ids.sorted())
    }

    @Test func stopsWhenOffline() async {
        let server = FakeServer { _ in throw URLError(.notConnectedToInternet) }
        await store(server).refresh((0..<50).map { "en/c\($0)" }, olderThan: 60)
        #expect(server.requests.count <= 4)
    }

    @Test func oneFailureDoesNotStopTheRest() async {
        let server = FakeServer { url in (url.lastPathComponent == "c0" ? 500 : 200, Self.priced) }
        let store = store(server)
        await store.refresh((0..<10).map { "en/c\($0)" }, olderThan: 60)
        #expect(server.requests.count == 10)
        #expect(store.stored((0..<10).map { "en/c\($0)" }).count == 9)
    }
}

actor Updates {
    var ids: [String] = []
    func add(_ id: String) { ids.append(id) }
}
