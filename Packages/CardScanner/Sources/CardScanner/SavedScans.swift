import Foundation

/// A line of the log beside the saved frames, one JSON object each. The app writes them and only ever adds: what a scan showed comes first, and what
/// the user did about it follows, each naming the frame. `SavedScan` puts them together.
public struct ScanLogLine: Codable, Equatable, Sendable {
    public enum Event: String, Codable, Sendable {
        /// The scanner answered with a card, asked which of some it was, or gave up.
        case scan, choose, abandoned
        /// The user chose one when asked. That alone doesn't say that it was the right one.
        case picked
        /// The scanned card was added. The scan was probably right.
        case confirmed
        /// It was the wrong card. Whatever was said about the scan before counts no more.
        case wrong
        /// The user searched for the card that it really was.
        case corrected
        /// What was said is taken back: nothing is known about the scan.
        case undone
    }

    /// A card the scanner considered, and how alike it was.
    public struct Considered: Codable, Equatable, Sendable {
        public var card: String
        public var similarity: Float

        public init(card: String, similarity: Float) { (self.card, self.similarity) = (card, similarity) }
    }

    public var event: Event
    public var frame: String?
    public var card: String?
    public var cards: [String]?
    /// The rule that the card was accepted by, as `ScanTracker.Match` names it. Only text, so that a rule that isn't there any more, or isn't
    /// there yet, doesn't make the line unreadable.
    public var how: String?
    public var ms: Double?
    public var frames: Int?
    public var similarity: Float?
    public var margin: Float?
    /// The best matches of the saved frame, the best first.
    public var considered: [Considered]?
    /// The card numbers read in the saved frame. Only what has the form of one: never other text.
    public var numbers: [String]?
    /// The stamp was seen in the saved frame.
    public var stamped: Bool?
    /// What scanned it: the versions of the app and of iOS, the kind of device, and the scanner's data. They can't be found again later.
    public var app: String?, system: String?, device: String?, data: String?
    /// The scans it may be sent to the server with, by a random name that only the user who scanned has. Nil: it is never sent.
    public var pile: String?

    public init(_ event: Event, frame: String?) { (self.event, self.frame) = (event, frame) }

    /// English ids are written without the language, as in the earliest logs.
    public static func short(_ id: String) -> String { id.hasPrefix("en/") ? String(id.dropFirst(3)) : id }
    public static func full(_ id: String) -> String { id.contains("/") ? id : "en/" + id }
}

/// A scan whose frame was saved, and what is known about it. Card ids have their language.
public struct SavedScan: Equatable, Sendable {
    /// What the scanner said.
    public enum Answer: Equatable, Sendable {
        case card(String)
        case asked([String])
        case gaveUp
    }

    public enum Truth: Equatable, Sendable {
        /// Nobody did anything that shows it.
        case unknown
        /// The scanned card was added.
        case confirmed(String)
        /// The answer was wrong, and this is the card.
        case corrected(String)
        /// The answer was wrong, and nobody said which card it was.
        case wrong
    }

    public let frame: String
    public let answer: Answer
    public internal(set) var truth: Truth
    /// The line with everything that was saved about the scan.
    public let line: ScanLogLine
    /// The number of lines about it, with the first one. The log is only added to, so more is said about it each time this is higher.
    public internal(set) var revision = 1

    /// The card it really is, if that is known.
    public var right: String? {
        switch truth {
        case .confirmed(let card), .corrected(let card): card
        case .unknown, .wrong: nil
        }
    }

    /// What every version can read of a line.
    private struct Named: Decodable { var frame: String }

    /// All scans of a log, in their order. Lines that can't be read, and events of other versions, are left out.
    /// - Parameter pile: only the scans that belong to it.
    public static func read(_ log: Data, pile: String? = nil) -> [SavedScan] {
        let decoder = JSONDecoder()
        var scans: [SavedScan] = [], places: [String: Int] = [:]
        for text in log.split(separator: 0x0A) {
            guard let line = try? decoder.decode(ScanLogLine.self, from: text), let frame = line.frame else {
                // Something that another version has said about it counts as a line all the same.
                if let place = (try? decoder.decode(Named.self, from: text)).flatMap({ places[$0.frame] }) { scans[place].revision += 1 }
                continue
            }
            let card = line.card.map(ScanLogLine.full)
            let answer: Answer? = switch line.event {
            case .scan: card.map(Answer.card)
            case .choose: .asked((line.cards ?? []).map(ScanLogLine.full))
            case .abandoned: .gaveUp
            default: nil
            }
            if let place = places[frame] { scans[place].revision += 1 }
            if let answer {
                guard places[frame] == nil, pile == nil || line.pile == pile else { continue }
                places[frame] = scans.count
                scans.append(SavedScan(frame: frame, answer: answer, truth: .unknown, line: line))
                continue
            }
            guard let place = places[frame] else { continue }
            switch line.event {
            case .confirmed: if let card { scans[place].truth = .confirmed(card) }
            case .corrected: if let card { scans[place].truth = .corrected(card) }
            case .wrong: scans[place].truth = .wrong
            case .undone: scans[place].truth = .unknown
            case .scan, .choose, .abandoned, .picked: break
            }
        }
        return scans
    }
}
