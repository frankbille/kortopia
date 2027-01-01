import CardScanner
import Foundation
import GRDB
import KortopiaKit
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let pineco = card(versions: ["normal", "reverse"])
private let saved = SavedCard(pineco)
private let usual = ["mint": 100, "near-mint": 100, "excellent": 90, "good": 75, "light-played": 55, "played": 40, "poor": 30]

private func text(_ lines: [CopyLine]) -> [String] {
    lines.map { line in "\(line.count) \(line.version) \(line.grading.map { "\($0.company) \($0.grade) \($0.number ?? "-")" } ?? line.condition)" }
}

private func queued(_ database: PortfolioDatabase) throws -> [String] {
    try database.db.read { try Row.fetchAll($0, sql: "SELECT * FROM change ORDER BY place") }.map {
        [$0["type"], $0["condition"], $0["grading"] == nil ? nil : "grading"].compactMap(\.self).joined(separator: " ")
    }
}

private struct Rig {
    let database: PortfolioDatabase, owned: Portfolio, page: CardCopies

    init(_ copies: [(String, Grading?)], prices: [VersionPrice] = [euro(10)]) throws {
        let database = try gradingDatabase()
        try database.db.write { _ = try PortfolioDatabase.save($0, ConditionShares(usual)) }
        // The first one is the newest.
        for (condition, grading) in copies.reversed() { try addCopy(database, pineco, "normal", condition, grading) }
        self.database = database
        owned = portfolio(database, catalog: try catalog(prices: [pineco.id: prices]))
        owned.prices.load([pineco.id])
        page = CardCopies(portfolio: owned, card: saved, opened: "normal", now: stepping())
    }

    var lines: [CopyLine] { page.lines }
}

struct GradedCopies {
    @Test func linesByWhatTheyAreGradedAndTheNumber() throws {
        let rig = try Rig([("good", nil), ("poor", cgc()), ("good", psa("9", "00001")), ("mint", psa("9", "00002")), ("played", psa("9")),
                           ("poor", psa("9")), ("", Grading(company: "moss", grade: "11")), ("", psa("10")), ("", nil)])
        #expect(text(rig.lines) == ["1 normal psa 10 -", "2 normal psa 9 -", "1 normal psa 9 00001", "1 normal psa 9 00002",
                                    "1 normal cgc pristine-10 -", "1 normal moss 11 -", "1 normal good", "1 normal "])
        #expect(rig.lines.filter { $0.grading != nil }.allSatisfy { $0.condition == "" })
        // Each copy as it is, also in a line of different conditions.
        #expect(rig.lines[1].shown.map(\.condition) == ["played", "poor"])
        #expect(rig.page.change(rig.lines[1], .all, .version("reverse")))
        #expect(text(rig.lines).last == "2 reverse psa 9 -")
    }

    @Test func gradingOneAmongEqualsChangesOnlyThat() throws {
        let rig = try Rig([("good", nil), ("good", nil), ("good", nil)])
        let line = rig.lines[0], one = rig.page.copy(of: line)
        #expect(one == line.copies[0])
        #expect(rig.page.grade(line, psa("9", "00001")))
        #expect(text(rig.lines) == ["1 normal psa 9 00001", "2 normal good"])
        #expect(rig.owned.copy(one.id)?.grading == psa("9", "00001") && rig.owned.copy(one.id)?.condition == "good")
        // The condition was kept, and counts again.
        #expect(rig.page.grade(rig.lines[0], nil))
        #expect(text(rig.lines) == ["3 normal good"] && rig.owned.totals.value == 22.5)
    }

    @Test func aCopyThatIsNotAsItWasIsLeftAlone() throws {
        let rig = try Rig([("good", nil), ("good", nil)])
        let line = rig.lines[0]
        #expect(rig.page.grade(line, psa()))
        #expect(!rig.page.grade(line, cgc()))
        #expect(rig.page.changedElsewhere && text(rig.lines) == ["1 normal psa 9 -", "1 normal good"])
    }

    @Test func aSheetNeverWaits() throws {
        let rig = try Rig([("good", nil), ("good", nil)])
        let page = CardCopies(portfolio: rig.owned, card: saved, opened: "normal") { Date(timeIntervalSince1970: 0) }
        page.changed([], page.lines)
        #expect(!page.addOne(to: page.lines[0]))
        #expect(page.grade(page.lines[0], psa()))
    }

    @Test func theConditionOfAllLeavesSlabsAlone() throws {
        let rig = try Rig([("poor", psa()), ("good", nil), ("", nil)])
        #expect(rig.page.change(rig.lines, .condition("mint")))
        #expect(text(rig.lines) == ["1 normal psa 9 -", "2 normal mint"])
        #expect(rig.lines[0].copies[0].condition == "poor")
        #expect(rig.page.change(rig.lines, .version("reverse")))
        #expect(text(rig.lines) == ["1 reverse psa 9 -", "2 reverse mint"])
    }

    @Test func oneMoreOfASlabNeverHasItsNumber() throws {
        let rig = try Rig([("poor", psa("9", "00001"))])
        try rig.database.pretendSent()
        #expect(rig.page.addOne(to: rig.lines[0]))
        #expect(text(rig.lines) == ["1 normal psa 9 -", "1 normal psa 9 00001"])
        #expect(rig.lines[0].copies[0].condition == "" && rig.lines[0].copies[0].grading == psa())
        // The card first, and the grading by itself, at the same time.
        #expect(try queued(rig.database) == ["add", "change grading"])
        let times = try rig.database.db.read { try Int64.fetchAll($0, sql: "SELECT at FROM change") }
        #expect(Set(times).count == 1)
        #expect(try rig.database.entries() == rig.owned.entries)
    }

    @Test func theCardGoesAlsoToAServerThatTakesNoGradings() async throws {
        let database = try PortfolioDatabase.inMemory()
        try database.pretendSent()
        try addCopy(database, pineco, "normal", "", psa())
        let request = try await database.nextRequest()
        #expect(request.changes.map(\.type) == [.add] && request.changes[0].grading == nil)
        #expect(try database.entries()[0].copies[0].grading == psa())
    }

    @Test func offlineChangesSurviveReopening() throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")
        defer { for end in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + end) } }
        let database = try PortfolioDatabase(url: url, owner: "someone")
        try database.store(SampleData.gradingCompanies)
        try addCopy(database, pineco, "normal", "good")
        try database.pretendSent()
        let owned = portfolio(database)
        #expect(CardCopies(portfolio: owned, card: saved, opened: nil).grade(owned.lines(of: saved.id)[0], psa("9", "00001")))
        database.close()
        let again = try PortfolioDatabase(url: url, owner: "someone")
        let reopened = portfolio(again)
        #expect(reopened.gradings == gradingList)
        #expect(text(reopened.lines(of: saved.id)) == ["1 normal psa 9 00001"] && reopened.unsent == 1)
        #expect(try queued(again) == ["change grading"])
    }

    @Test func theCompaniesComeWithAReload() async throws {
        let database = try PortfolioDatabase.inMemory(), owned = portfolio(database)
        #expect(owned.gradings == GradingList())
        try database.store(SampleData.gradingCompanies)
        await owned.reload()
        #expect(owned.gradings == gradingList)
    }

    /// The server's rule, once more: the price, or else the lowest offer. The share for the condition only of a price, and never of a slab.
    private func server(_ price: VersionPrice, _ condition: String, graded: Bool) -> Int? {
        guard let value = price.eur ?? price.eurLow else { return nil }
        let cents = Int((value * 100).rounded())
        guard !graded, price.eur != nil, let percent = usual[condition] else { return cents }
        return Int((Double(cents * percent) / 100).rounded(.up))
    }

    @Test(arguments: [[8.47, nil], [12.55, 3], [nil, 4.99], [0.01, nil], [nil, nil]] as [[Double?]])
    func worthAgreesWithTheServerToTheCent(_ prices: [Double?]) throws {
        let price = euro(prices[0], low: prices[1])
        let copies: [(String, Grading?)] = usual.keys.sorted().flatMap { [($0, nil), ($0, psa())] }
            + [("", nil), ("", cgc()), ("psa-10", nil), ("poor", Grading(company: "moss", grade: "11"))]
        let rig = try Rig(copies, prices: [price])
        let expected = copies.compactMap { server(price, $0.0, graded: $0.1 != nil) }
        let entry = rig.owned.entries[0]
        guard price.value != nil else {
            #expect(rig.owned.worth(of: entry) == nil && rig.owned.total(of: rig.lines).unpriced == copies.count)
            return
        }
        let total = expected.reduce(0, +)
        #expect(rig.owned.worth(of: entry)?.cents == Double(total))
        #expect(rig.owned.total(of: rig.lines).worth?.cents == Double(total))
        #expect(rig.owned.totals.value == Double(total) / 100)
        #expect(rig.owned.worth(addedAfter: Day(Date(timeIntervalSince1970: 0))) == total)
        for copy in entry.copies {
            let worth = rig.owned.price(of: pineco.id, version: "normal", condition: copy.condition, grading: copy.grading)?.worth
            #expect(worth?.cents == server(price, copy.condition, graded: copy.grading != nil).map(Double.init))
            if copy.grading != nil { #expect(worth?.calculated == false) }
        }
    }

    @Test func whatASlabIsWorthAndWhatIsSaidAboutIt() throws {
        let rig = try Rig([("poor", psa()), ("poor", psa("10")), ("good", psa("10")), ("poor", nil)])
        let parts = rig.lines.compactMap(rig.owned.part)
        #expect(parts == [
            .init(count: 2, copy: CopyPrice(price: 1000, cents: 1000, basis: .asUngraded)),
            .init(count: 1, copy: CopyPrice(price: 1000, cents: 1000, basis: .asUngraded)),
            .init(count: 1, copy: CopyPrice(price: 1000, cents: 300, basis: .condition(30))),
        ])
        #expect(rig.owned.total(of: Array(rig.lines.prefix(2))).worth == Portfolio.Worth(cents: 3000, calculated: false, asUngraded: true))
        let english = inEuro("en_US")
        #expect(parts.map(english.explanation) == ["€10.00 each · price of a card that isn't graded", "Price of a card that isn't graded",
                                                   "30% of €10.00"])
    }
}
