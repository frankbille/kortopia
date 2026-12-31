import Foundation
import GRDB

public enum TradeError: Error, Equatable {
    /// There are cards of another trade.
    case started
}

/// What a trade did to the portfolio, so that it can be undone.
public struct FinishedTrade: Sendable {
    /// The comparison as it was.
    public let cards: [TradeCard]
    /// The rows of `copy` that were taken out, every column of them and the rowid.
    let removed: [[(column: String, value: DatabaseValue)]]
    /// The copies that came in.
    let added: [String]

    public var removedCopies: [String] { values("id") }
    /// The cards that came in, each with its new copy.
    public var arrived: [(card: TradeCard, copy: String)] { zip(Self.incoming(cards), added).map { ($0, $1) } }

    /// Those on their side, in the order they are added: the one at the top of the side last, and so it is the newest.
    static func incoming(_ cards: [TradeCard]) -> [TradeCard] { cards.filter { $0.side == .theirs }.sorted { $0.place < $1.place } }
    /// The cards whose copies the trade changed.
    public var cardIDs: Set<String> { Set(cards.map(\.card.id) + values("cardID")) }

    private func values(_ column: String) -> [String] {
        removed.compactMap { row in row.first { $0.column == column }.flatMap { String.fromDatabaseValue($0.value) } }
    }
}

/// Without the rows as they were: they are plain columns, and the number on a label is one of them.
extension FinishedTrade: CustomStringConvertible, CustomReflectable {
    public var description: String { "a trade: \(removed.count) out, \(added.count) in" }
    public var customMirror: Mirror { Mirror(self, children: ["cards": cards, "removedCopies": removedCopies, "added": added]) }
}

/// The comparison of two sides of a trade. It is only on this phone: nothing of it is queued or sent. The portfolio is only touched when the
/// user finishes the trade, or undoes that.
extension PortfolioDatabase {
    /// The highest place first.
    public func tradeCards() throws -> [TradeCard] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM tradeCard ORDER BY place DESC").compactMap { row in
                guard let id = UUID(uuidString: row["id"]), let side = TradeCard.Side(rawValue: row["side"]) else { return nil }
                let card = SavedCard(id: row["cardID"], name: row["name"], number: row["number"], setID: row["setID"], setName: row["setName"],
                                     versions: Self.decode(row["versions"]))
                return TradeCard(id: id, card: card, side: side, version: row["version"], condition: row["condition"], grading: Self.grading(row), copy: row["copy"],
                                 versionChosen: row["versionChosen"], conditionChosen: row["conditionChosen"], numberOnly: row["numberOnly"],
                                 stamp: row["stamp"], place: row["place"])
            }
        }
    }

    /// These as they are now, and without those removed, all of it or nothing.
    public func saveTrade(_ cards: [TradeCard], removing: [UUID] = []) throws {
        try db.write { try Self.saveTrade($0, cards, removing: removing) }
    }

    private static func saveTrade(_ db: Database, _ cards: [TradeCard], removing: [UUID] = []) throws {
        for id in removing { try db.execute(sql: "DELETE FROM tradeCard WHERE id = ?", arguments: [id.uuidString]) }
        for trade in cards {
            let card = trade.card
            try db.execute(sql: """
                INSERT OR REPLACE INTO tradeCard (id, side, cardID, name, number, setID, setName, versions, version, condition, copy,
                    versionChosen, conditionChosen, numberOnly, place, gradingCompany, grade, gradingNumber, stamp)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [trade.id.uuidString, trade.side.rawValue, card.id, card.name, card.number, card.setID, card.setName,
                                 String(decoding: try JSONEncoder().encode(card.versions), as: UTF8.self), trade.version, trade.condition,
                                 trade.copy, trade.versionChosen, trade.conditionChosen, trade.numberOnly, trade.place,
                                 trade.grading?.company, trade.grading?.grade, trade.grading?.number, trade.stamp])
        }
    }

    // MARK: Finishing

    /// Takes the copies of `taking` out of the portfolio, adds the cards on their side to it, and empties the comparison, all of it or nothing.
    /// Throws `PortfolioError.changed`, and does nothing, if a copy is gone, isn't as it was shown, or is given twice.
    public func finishTrade(_ cards: [TradeCard], taking: [ShownCopy], at time: Date = Date()) throws -> FinishedTrade {
        try db.write { db in
            guard Set(taking.map(\.id)).count == taking.count else { throw PortfolioError.changed }
            // All are looked at before anything is written.
            let rows = try taking.map { copy in
                guard let row = try Self.row(db, of: copy) else { throw PortfolioError.changed }
                return row.map { (column: $0, value: $1) }
            }
            for copy in taking {
                try db.execute(sql: "DELETE FROM copy WHERE id = ?", arguments: [copy.id])
                try Self.queue(db, PortfolioChange(id: Self.newID(), type: .remove, copy: copy.id, at: time.milliseconds))
            }
            let round = try FeedPosition.read(db, Self.feed).round
            var added: [String] = []
            for trade in FinishedTrade.incoming(cards) {
                let id = Self.newID()
                try Self.save(db, PortfolioAnswer.Copy(id: id, card: trade.card, version: trade.version, condition: trade.condition,
                                                       addedAt: time.milliseconds), onServer: false, round: round)
                try Self.queue(db, PortfolioChange(id: Self.newID(), type: .add, copy: id, card: trade.card, version: trade.version,
                                                   condition: trade.condition.isEmpty ? nil : trade.condition, at: time.milliseconds))
                added.append(id)
            }
            try db.execute(sql: "DELETE FROM tradeCard")
            return FinishedTrade(cards: cards, removed: rows, added: added)
        }
    }

    /// Takes out what came in, puts back the copies that went out as they were, and brings the comparison back, all of it or nothing.
    /// Throws `TradeError.started`, and does nothing, if there are cards of another trade.
    public func undoTrade(_ trade: FinishedTrade, at time: Date = Date()) throws {
        try db.write { db in
            guard try !Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM tradeCard)")! else { throw TradeError.started }
            // First, so that their rows are free again for the ones that come back.
            for id in trade.added {
                try db.execute(sql: "DELETE FROM copy WHERE id = ?", arguments: [id])
                if db.changesCount > 0 { try Self.queue(db, PortfolioChange(id: Self.newID(), type: .remove, copy: id, at: time.milliseconds)) }
            }
            for row in trade.removed {
                // By the columns it had, so that one that is added to the table later isn't lost here.
                var columns = Dictionary(uniqueKeysWithValues: row.map { ($0.column, $0.value) })
                let id: String = String.fromDatabaseValue(columns["id"]!)!
                if try Self.exists(db, id) { continue }
                if try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM copy WHERE rowid = ?)", arguments: [columns["rowid"]!])! {
                    columns["rowid"] = nil
                }
                let names = columns.keys.sorted()
                try db.execute(sql: """
                    INSERT INTO copy (\(names.map(\.quotedDatabaseIdentifier).joined(separator: ", ")))
                    VALUES (\(databaseQuestionMarks(count: names.count)))
                    """, arguments: StatementArguments(names.map { columns[$0]! }))
                try Self.queue(db, PortfolioChange(id: Self.newID(), type: .restore, copy: id, at: time.milliseconds))
            }
            try Self.saveTrade(db, trade.cards)
        }
    }
}
