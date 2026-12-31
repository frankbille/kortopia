import CardScanner
import Foundation
import KortopiaKit

/// What the user has said about sending the results of their scans, and how far that has come. In their own folder, which goes when they sign out: so
/// a yes is never anybody else's, and neither is a scan.
nonisolated struct ScanResultsState: Codable, Equatable, Sendable {
    /// The scans that belong to one collection on the server. **Only a scan that was marked with it when it was scanned is ever sent.** So nobody has to
    /// find out afterwards whose a scan is, if they had said yes by then, or if it is from before the user deleted theirs: another pile has
    /// begun since, and nobody looks for the old one.
    struct Pile: Codable, Equatable, Sendable {
        /// Made for this pile alone. Also what the ids of its scans are made from.
        var id = UUID()
        /// The server's number for the collection.
        let collection: Int64
    }

    struct Replays: Codable, Equatable, Sendable {
        /// The version of the app and of the scanner's data.
        var version: String
        /// The frames it has answered.
        var frames: Set<String> = []
    }

    /// Nil: the user hasn't been asked.
    var answer: Bool?
    /// When this user first had the app open here.
    var since: Date?
    /// Whether the server takes any, as it said at `looked`.
    var takes: Bool?
    var looked: Date?
    /// Nil until the user has said yes and the server has said the number.
    var pile: Pile?
    /// By the scan's frame, the last revision that the server has. 0: it was sent, and the answer never came.
    var taken: [String: Int] = [:]
    /// The last revision that the server refused.
    var refused: [String: Int] = [:]
    /// How many the server has, as it said last.
    var count = 0
    /// After so many days the server deletes a scan.
    var keptDays: Int?
    var replays: Replays?

    /// Begins anew: nothing that was scanned until now is sent any more.
    mutating func begin(_ pile: Pile?) {
        self.pile = pile
        (taken, refused, replays) = ([:], [:], nil)
    }

    /// The scans that the server should hear of now. Those with a known answer, those the scanner gave up on, and those it has heard of before that
    /// something else is known about now, which can be that nothing is.
    func due(_ scans: [SavedScan], at now: Date) -> [SavedScan] {
        scans.filter { scan in
            scan.revision > max(taken[scan.frame] ?? 0, refused[scan.frame] ?? 0) && !isTooOld(scan.frame, at: now)
                && (scan.right != nil || scan.answer == .gaveUp || taken[scan.frame] != nil)
        }
    }

    func isTooOld(_ frame: String, at now: Date) -> Bool {
        guard let keptDays, let ms = Double(frame) else { return false }
        return now.timeIntervalSince1970 - ms / 1000 > Double(keptDays) * 86_400
    }

    /// What the server has deleted by itself needn't be remembered.
    mutating func forgetOld(at now: Date) {
        taken = taken.filter { !isTooOld($0.key, at: now) }
        refused = refused.filter { !isTooOld($0.key, at: now) }
    }
}

/// One small file, written whole.
nonisolated struct ScanResultsFile: Sendable {
    let url: URL

    /// - Parameter folder: `AccountStore.scansFolder`.
    init(folder: URL) { url = folder.appending(path: "results.json") }

    /// A file that can't be read is as none: then the user is asked again, and nothing from before is sent.
    func read() -> ScanResultsState {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ScanResultsState.self, from: $0) } ?? ScanResultsState()
    }

    func write(_ state: ScanResultsState) throws { try JSONEncoder().encode(state).write(to: url, options: .atomic) }

    /// Also possible when the phone is full.
    func delete() { try? FileManager.default.removeItem(at: url) }
}

nonisolated extension SentAnswer {
    /// Nil if it can't be sent, as when it was saved before the app wrote down its version.
    init?(_ line: ScanLogLine) {
        let kind: Kind
        switch line.event {
        case .scan:
            guard let card = line.card, let rule = line.how else { return nil }
            kind = .card(ScanLogLine.full(card), rule: rule)
        case .choose: kind = .asked((line.cards ?? []).map(ScanLogLine.full))
        case .abandoned: kind = .gaveUp
        default: return nil
        }
        self.init(kind, app: line.app, system: line.system, data: line.data,
                  considered: (line.considered ?? []).map { (ScanLogLine.full($0.card), $0.similarity) }, numbers: line.numbers ?? [])
    }
}

nonisolated extension SentScan {
    /// Nil if it can't be sent, or isn't of this pile.
    init?(_ scan: SavedScan, of pile: ScanResultsState.Pile) {
        guard scan.line.pile == pile.id.uuidString, let at = Int64(scan.frame), let answer = SentAnswer(scan.line) else { return nil }
        let truth: Truth = switch scan.truth {
        case .unknown: .unknown
        case .wrong: .wrong
        case .confirmed(let card): .confirmed(card)
        case .corrected(let card): .corrected(card)
        }
        self.init(id: pile.id(of: scan.frame), revision: scan.revision, at: at, device: scan.line.device, frames: scan.line.frames, answer: answer, truth: truth)
    }
}

nonisolated extension ScanResultsState.Pile {
    func id(of frame: String) -> UUID { UUID(frame, in: id) }
}
