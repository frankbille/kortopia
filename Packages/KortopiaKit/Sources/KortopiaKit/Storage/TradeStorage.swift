import Foundation
import GRDB

/// The comparison of two sides of a trade. It is only on this phone: nothing of it is queued or sent, and the portfolio is never touched.
extension PortfolioDatabase {
    /// The highest place first.
    public func tradeCards() throws -> [TradeCard] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM tradeCard ORDER BY place DESC").compactMap { row in
                guard let id = UUID(uuidString: row["id"]), let side = TradeCard.Side(rawValue: row["side"]) else { return nil }
                let card = SavedCard(id: row["cardID"], name: row["name"], number: row["number"], setID: row["setID"], setName: row["setName"],
                                     versions: Self.decode(row["versions"]))
                return TradeCard(id: id, card: card, side: side, version: row["version"], condition: row["condition"], copy: row["copy"],
                                 versionChosen: row["versionChosen"], conditionChosen: row["conditionChosen"], numberOnly: row["numberOnly"],
                                 place: row["place"])
            }
        }
    }

    /// These as they are now, and without those removed, all of it or nothing.
    public func saveTrade(_ cards: [TradeCard], removing: [UUID] = []) throws {
        try db.write { db in
            for id in removing { try db.execute(sql: "DELETE FROM tradeCard WHERE id = ?", arguments: [id.uuidString]) }
            for trade in cards {
                let card = trade.card
                try db.execute(sql: """
                    INSERT OR REPLACE INTO tradeCard (id, side, cardID, name, number, setID, setName, versions, version, condition, copy,
                        versionChosen, conditionChosen, numberOnly, place) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [trade.id.uuidString, trade.side.rawValue, card.id, card.name, card.number, card.setID, card.setName,
                                     String(decoding: try JSONEncoder().encode(card.versions), as: UTF8.self), trade.version, trade.condition,
                                     trade.copy, trade.versionChosen, trade.conditionChosen, trade.numberOnly, trade.place])
            }
        }
    }
}
