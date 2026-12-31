import Foundation

/// Which card each saved scan showed, as far as the portfolio says: a scan's card is confirmed as long as a copy that was added from it is known to
/// be there, or left in a trade. Only what becomes different is logged, so it is said once, whatever added or removed the copy.
final class ScanAnswers {
    private let log: ScanLog
    /// By the stamp of the scan, the card that is confirmed now.
    private var confirmed: [String: String] = [:]

    init(_ log: ScanLog) { self.log = log }

    func follow(_ additions: [Portfolio.Addition]) {
        var now: [String: String] = [:]
        for addition in additions {
            if let stamp = addition.stamp { now[stamp] = addition.cardID }
        }
        for stamp in Set(confirmed.keys).union(now.keys).sorted() where confirmed[stamp] != now[stamp] {
            if let card = now[stamp] { log.confirmed(card, stamp: stamp) } else { log.undone(stamp: stamp) }
        }
        confirmed = now
    }
}
