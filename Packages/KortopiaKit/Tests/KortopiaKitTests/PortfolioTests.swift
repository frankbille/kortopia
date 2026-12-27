import Foundation
import GRDB
import Testing
@testable import KortopiaKit

@Suite struct PortfolioTests {
    let database = try! PortfolioDatabase.inMemory()

    @Test func addingMergesByCardAndVersion() throws {
        let first = try database.add(card(), version: "normal")
        let second = try database.add(card(), version: "normal", quantity: 2)
        try database.add(card(), version: "reverse")
        try database.add(card("sv01-002"), version: "normal")
        #expect(second.id == first.id && second.quantity == 3 && second.addedAt == first.addedAt)
        #expect(try database.entries().count == 3)
        #expect(try database.entries().contains(second))
    }

    @Test func quantityAndRemovalCanBeUndone() throws {
        let entry = try database.add(card(), version: "normal", quantity: 2)
        #expect(try database.setQuantity(5, of: entry)?.quantity == 5)
        try database.restore(entry)
        #expect(try database.entries() == [entry])

        #expect(try database.setQuantity(0, of: entry) == nil)
        #expect(try database.entries().isEmpty)
        #expect(throws: PortfolioError.entryNotFound) { try database.setQuantity(1, of: entry) }
        try database.restore(entry)
        #expect(try database.entries() == [entry])

        try database.remove(entry)
        #expect(try database.entries().isEmpty)
        try database.restore(entry)
        #expect(try database.entries() == [entry])
    }

    @Test func restoringOverANewEntrySetsTheEarlierQuantity() throws {
        let old = try database.add(card(), version: "normal", quantity: 3)
        try database.remove(old)
        let new = try database.add(card(), version: "normal")
        try database.restore(old)
        let entries = try database.entries()
        #expect(entries.map(\.id) == [new.id])
        #expect(entries.first?.quantity == 3)
    }

    @Test func changingVersion() throws {
        let entry = try database.add(card(), version: "", quantity: 2)
        let changed = try database.changeVersion(entry, to: "reverse")
        #expect(changed.id == entry.id && changed.version == "reverse" && changed.quantity == 2)
        try database.restore(entry)
        #expect(try database.entries() == [entry])
    }

    @Test func changingVersionMergesAndCanBeUndone() throws {
        let normal = try database.add(card(), version: "normal", quantity: 2)
        let reverse = try database.add(card(), version: "reverse", quantity: 3)
        let merged = try database.changeVersion(normal, to: "reverse")
        #expect(merged.id == reverse.id && merged.quantity == 5)
        #expect(try database.entries() == [merged])
        try database.restore(normal)
        try database.restore(reverse)
        #expect(try Set(database.entries()) == [normal, reverse])
    }

    @Test func staysAfterReopening() throws {
        let url = temporaryDirectory().appending(path: "nested/portfolio.sqlite")
        let entry = try PortfolioDatabase(url: url).add(card(), version: "normal", quantity: 4)
        #expect(try PortfolioDatabase(url: url).entries() == [entry])
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == false)
    }

    @Test func refusesANewerDatabaseAndLeavesItAlone() throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        try PortfolioDatabase(url: url).add(card(), version: "normal")
        var newer = PortfolioDatabase.migrator
        newer.registerMigration("v99") { try $0.execute(sql: "CREATE TABLE future (id TEXT)") }
        try newer.migrate(DatabaseQueue(path: url.path))
        let before = try Data(contentsOf: url)
        #expect(throws: PortfolioError.newerVersion) { try PortfolioDatabase(url: url) }
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func refusesACorruptFileAndLeavesItAlone() throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        let garbage = Data(String(repeating: "not a database ", count: 500).utf8)
        try garbage.write(to: url)
        #expect(throws: (any Error).self) { try PortfolioDatabase(url: url) }
        #expect(try Data(contentsOf: url) == garbage)
    }

    @Test func refusesADamagedDatabaseAndLeavesItAlone() throws {
        let url = temporaryDirectory().appending(path: "portfolio.sqlite")
        do {
            let database = try PortfolioDatabase(url: url)
            for number in 0..<200 { try database.add(card("sv01-\(number)"), version: "normal") }
        }
        var data = try Data(contentsOf: url)
        data.replaceSubrange(data.count / 2..<data.count, with: Data(repeating: 0xA5, count: data.count - data.count / 2))
        try data.write(to: url)
        #expect(throws: (any Error).self) { try PortfolioDatabase(url: url) }
        #expect(try Data(contentsOf: url) == data)
    }

    /// See Fixtures/README.md.
    @Test func opensAVersion1Database() throws {
        let url = temporaryDirectory().appending(path: "v1.sqlite")
        try fixture("v1.sqlite").write(to: url)
        let database = try PortfolioDatabase(url: url)
        let entries = try database.entries()
        #expect(entries.map(\.card.id) == ["en/sv08.5-074", "en/sv01-001", "en/sv01-001"])
        #expect(entries.map(\.version) == ["", "reverse", "normal"])
        #expect(entries.map(\.quantity) == [1, 3, 2])
        #expect(entries.last?.card == card())
        #expect(try database.prices(["en/sv01-001"])["en/sv01-001"]?.prices.value(for: "normal") == 0.04)
    }

    @Test func sampleData() throws {
        let database = try SampleData.database()
        let entries = try database.entries()
        #expect(entries.count == SampleData.samples.count)
        #expect(entries.contains { $0.quantity > 1 } && entries.contains { $0.version.hasPrefix("reverse") })
        let prices = try database.prices(entries.map(\.card.id))
        #expect(entries.allSatisfy { prices[$0.card.id]?.prices.value(for: $0.version) != nil })
    }
}
