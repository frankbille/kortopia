import CardScanner
import Foundation
import GRDB
import KortopiaKit
import Testing
@testable import AppLogic

/// Copies in these conditions, as the portfolio has them.
private func copies(_ conditions: String...) -> [PortfolioCopy] {
    let database = try! PortfolioDatabase.inMemory()
    for condition in conditions {
        let ids = try! database.add(SavedCard(card()), version: "normal")
        try! database.change(ids, condition: condition)
    }
    return try! database.entries().first?.copies ?? []
}

struct ConditionNames {
    /// The server has these, and later versions read them.
    @Test func theCodesNeverChange() {
        #expect(CardCondition.allCases.map(\.rawValue) == ["mint", "near-mint", "excellent", "good", "light-played", "played", "poor"])
    }

    @Test func namesAndShortNames() {
        #expect(CardCondition.allCases.map(\.name) == ["Mint", "Near Mint", "Excellent", "Good", "Light Played", "Played", "Poor"])
        #expect(CardCondition.allCases.map(\.short) == ["MT", "NM", "EX", "GD", "LP", "PL", "PO"])
        #expect(CardCondition.name("near-mint") == "Near Mint" && CardCondition.short("near-mint") == "NM")
        #expect(CardCondition.name("") == "Not set" && CardCondition.short("") == "–")
        #expect(CardCondition.name("psa-10") == "Psa 10" && CardCondition.short("psa-10") == "Psa 10")
    }

    @Test func eachOnceBestFirstThenUnknownThenNotSet() {
        let counts = CardCondition.counts(copies("", "psa-10", "played", "bgs-9", "near-mint", "played"))
        #expect(counts.map(\.code) == ["near-mint", "played", "bgs-9", "psa-10", ""])
        #expect(counts.map(\.count) == [1, 2, 1, 1, 1])
    }

    @Test func summaries() {
        #expect(CardCondition.summary(copies("near-mint", "near-mint")) == "Near Mint")
        #expect(CardCondition.summary(copies("", "")) == "Not set")
        #expect(CardCondition.summary(copies("played", "near-mint", "", "near-mint")) == "2 Near Mint, 1 Played, 1 not set")
        #expect(CardCondition.summary(copies("psa-10", "")) == "1 Psa 10, 1 not set")
    }

    @Test func shortSummaries() {
        #expect(CardCondition.shortSummary(copies("", "")) == nil)
        #expect(CardCondition.shortSummary([]) == nil)
        #expect(CardCondition.shortSummary(copies("near-mint", "near-mint")) == "NM")
        #expect(CardCondition.shortSummary(copies("", "light-played", "near-mint")) == "NM/LP/–")
        #expect(CardCondition.shortSummary(copies("", "played", "near-mint", "excellent")) == "NM/EX/…")
        #expect(CardCondition.shortSummary(copies("psa-10")) == "Psa 10")
    }
}

struct PortfolioConditions {
    private func conditions(_ owned: Portfolio) -> [String] { owned.entries.flatMap(\.copies).map(\.condition) }

    /// Three copies, newest first: none, "played", "near-mint".
    private func three(_ owned: Portfolio) {
        for _ in 0..<3 { owned.add(card(), version: "normal") }
        let entry = owned.entries[0]
        owned.setCondition("played", of: [entry.copies[1]], in: entry)
        owned.setCondition("near-mint", of: [entry.copies[2]], in: entry)
    }

    /// Without shares from a server, nothing follows the condition.
    @Test func aConditionChangesNothingThatIsCounted() throws {
        let owned = portfolio(catalog: try catalog(prices: ["en/sv01-001": [euro(3)]]))
        for _ in 0..<3 { owned.add(card(), version: "normal") }
        let entry = owned.entries[0], totals = owned.totals
        var changes = 0
        owned.changed = { changes += 1 }
        #expect(owned.setCondition("poor", of: [entry.copies[1]], in: entry))
        #expect(changes == 1 && conditions(owned) == ["", "poor", ""])
        #expect(owned.entries.map(\.quantity) == [3] && owned.owned(card().id) == ["normal": 3])
        #expect(owned.totals == totals && owned.value(of: owned.entries[0]) == 9)
        owned.add(card(), version: "normal")
        #expect(conditions(owned) == ["", "", "poor", ""])
    }

    @Test func oneInAConditionIsTheNewestOfThem() {
        let owned = portfolio()
        three(owned)
        owned.add(card(), version: "normal")
        let entry = owned.entries[0]
        owned.setCondition("played", of: [entry.copies[0]], in: entry)
        #expect(conditions(owned) == ["played", "", "played", "near-mint"])
        let newest = entry.copies[0].id
        #expect(owned.removeOne(of: entry, condition: "played"))
        #expect(conditions(owned) == ["", "played", "near-mint"] && !owned.entries[0].copies.contains { $0.id == newest })
        // What the screen had is old: it is the copy that is there now.
        #expect(owned.removeOne(of: entry, condition: "played"))
        #expect(conditions(owned) == ["", "near-mint"])
        #expect(!owned.removeOne(of: entry, condition: "played"))
        #expect(!owned.saveFailed)
    }

    @Test func fewerCopiesInOneConditionTakeTheNewest() {
        let owned = portfolio()
        for _ in 0..<3 { owned.add(card(), version: "normal") }
        let entry = owned.entries[0]
        owned.setCondition("good", of: entry.copies, in: entry)
        #expect(owned.setQuantity(2, of: owned.entries[0]))
        #expect(owned.entries[0].copies.map(\.id) == entry.copies.dropFirst().map(\.id))
    }

    @Test func anotherVersionThatWasThereKeepsEveryCondition() {
        let owned = portfolio()
        three(owned)
        owned.add(card(), version: "reverse")
        let reverse = owned.entries.first { $0.version == "reverse" }!
        owned.setCondition("mint", of: reverse.copies, in: reverse)
        let merged = owned.changeVersion(of: owned.entries.first { $0.version == "normal" }!, to: "reverse")
        #expect(merged?.copies.map(\.condition) == ["mint", "", "played", "near-mint"])
    }

    @Test func undoOfAScanKeepsTheOthers() {
        let owned = portfolio(), scan = UUID()
        three(owned)
        owned.add(card(), version: "normal", scan: scan)
        #expect(owned.undo(scan: scan, version: "normal"))
        #expect(conditions(owned) == ["", "played", "near-mint"])
    }

    @Test func aFailedWriteIsReported() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "AppLogicTests-\(UUID().uuidString)/p.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let database = try PortfolioDatabase(url: url, owner: "me"), owned = portfolio(database)
        owned.add(card(), version: "normal")
        try DatabaseQueue(path: url.path).write { try $0.execute(sql: "CREATE TRIGGER no BEFORE INSERT ON change BEGIN SELECT RAISE(ABORT, 'no'); END") }
        #expect(!owned.setCondition("good", of: owned.entries[0].copies, in: owned.entries[0]))
        #expect(owned.saveFailed && conditions(owned) == [""])
    }

    @Test func theSetCountsAndIsWorthTheSame() throws {
        let owned = portfolio(catalog: try catalog(prices: ["en/sv01-001": [euro(2)]]))
        for _ in 0..<2 { owned.add(card(), version: "normal") }
        let set = SetModel(id: "en/sv01", name: "Scarlet & Violet", portfolio: owned, list: CardList(catalog: .inMemory()))
        let totals = set.totals, worth = set.worth(set.items(.owned, .init(.number))[0])
        owned.setCondition("played", of: [owned.entries[0].copies[0]], in: owned.entries[0])
        let item = set.items(.owned, .init(.number))[0]
        #expect(set.totals == totals && set.worth(item) == worth && item.quantity == 2 && set.ownedCount == 1)
    }
}
