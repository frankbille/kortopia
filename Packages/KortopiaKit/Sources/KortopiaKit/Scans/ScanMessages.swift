import Foundation

// What is sent about scans: "What came of scans" in the server's docs/API.md. There is no field for a picture. Everything else is checked here to have
// the form it has in the contract, so that nothing the camera may have read in a room gets out as something it isn't.

/// What the scanner answered. Nil instead of one that the server would refuse.
public struct SentAnswer: Encodable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case card(String, rule: String)
        case asked([String])
        case gaveUp
    }

    public struct Considered: Encodable, Equatable, Sendable {
        let card: String
        let similarity: Double
    }

    static let most = 12

    let app, system, data, answer: String
    let card, rule: String?
    let cards: [String]?
    let considered: [Considered]?
    let numbers: [String]?

    /// - Parameters:
    ///   - considered: the cards that were most alike, the best first. The 12 best are sent, and always the one that it answered with, if it is there.
    ///   - numbers: what was read. Only what has the form of a card's number is sent.
    public init?(_ kind: Kind, app: String?, system: String?, data: String?, considered: [(card: String, similarity: Float)], numbers: [String]) {
        guard let app, let system, let data, ScanForm.app.fits(app), ScanForm.system.fits(system), ScanForm.data.fits(data) else { return nil }
        (self.app, self.system, self.data) = (app, system, data)
        switch kind {
        case .card(let id, let name):
            guard ScanForm.card.fits(id), ScanForm.rule.fits(name) else { return nil }
            (answer, card, rule, cards) = ("card", id, name, nil)
        case .asked(let ids):
            let offered = Self.unique(ids, by: \.self).filter(ScanForm.card.fits).prefix(Self.most)
            guard !offered.isEmpty else { return nil }
            (answer, card, rule, cards) = ("asked", nil, nil, Array(offered))
        case .gaveUp: (answer, card, rule, cards) = ("gave-up", nil, nil, nil)
        }
        var best = Self.unique(considered, by: \.card).filter { ScanForm.card.fits($0.card) && (-1.01...1.01).contains($0.similarity) }
        let answered = card
        if let place = best.firstIndex(where: { $0.card == answered }), place >= Self.most { best.swapAt(place, Self.most - 1) }
        // In ten-thousandths, as the server saves them.
        let sent = best.prefix(Self.most).map { Considered(card: $0.card, similarity: (Double($0.similarity) * 10_000).rounded() / 10_000) }
        self.considered = sent.isEmpty ? nil : sent
        let read = Self.unique(numbers, by: \.self).filter(ScanForm.number.fits).prefix(Self.most)
        self.numbers = read.isEmpty ? nil : Array(read)
    }

    private static func unique<T>(_ items: [T], by name: (T) -> String) -> [T] {
        var seen = Set<String>()
        return items.filter { seen.insert(name($0)).inserted }
    }
}

/// A scan with all that is known about it. The same one can be sent again: the server goes by its id and revision.
public struct SentScan: Encodable, Equatable, Sendable {
    public enum Truth: Equatable, Sendable {
        case unknown, wrong
        case confirmed(String), corrected(String)
    }

    public let id: String
    let revision: Int
    let at: Int64
    let device: String
    let frames: Int?
    let truth: String
    let rightCard: String?
    let answer: SentAnswer

    private enum CodingKeys: CodingKey { case id, revision, at, device, frames, truth, rightCard }

    /// - Parameter at: when it was scanned, in milliseconds.
    public init?(id: UUID, revision: Int, at: Int64, device: String?, frames: Int?, answer: SentAnswer, truth: Truth) {
        guard let device, ScanForm.device.fits(device), at > 0, (1...1_000_000).contains(revision) else { return nil }
        (self.id, self.revision, self.at, self.device, self.answer) = (id.uuidString.lowercased(), revision, at, device, answer)
        self.frames = frames.flatMap { (1...1_000_000).contains($0) ? $0 : nil }
        switch truth {
        case .unknown: (self.truth, rightCard) = ("unknown", nil)
        case .wrong: (self.truth, rightCard) = ("wrong", nil)
        case .confirmed(let card): (self.truth, rightCard) = ("confirmed", card)
        case .corrected(let card): (self.truth, rightCard) = ("corrected", card)
        }
        if let rightCard, !ScanForm.card.fits(rightCard) { return nil }
    }

    public func encode(to encoder: any Encoder) throws {
        try answer.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(revision, forKey: .revision)
        try fields.encode(at, forKey: .at)
        try fields.encode(device, forKey: .device)
        try fields.encodeIfPresent(frames, forKey: .frames)
        try fields.encode(truth, forKey: .truth)
        try fields.encodeIfPresent(rightCard, forKey: .rightCard)
    }
}

/// What a version of the scanner answers for the saved picture of a scan that the server has.
public struct SentReplay: Encodable, Equatable, Sendable {
    /// The id of the scan.
    public let scan: String
    let answer: SentAnswer

    private enum CodingKeys: CodingKey { case scan }

    public init(scan: UUID, answer: SentAnswer) { (self.scan, self.answer) = (scan.uuidString.lowercased(), answer) }

    public func encode(to encoder: any Encoder) throws {
        try answer.encode(to: encoder)
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(scan, forKey: .scan)
    }
}

/// What the server has of the user's scans.
public struct ScanCollection: Decodable, Sendable {
    public let receiving: Bool
    /// Another one each time the user deletes their scans.
    public let collection: Int64
    public let scans: Int
    public let keptDays: Int
}

/// The answer to what was sent. All that isn't in `refused` is saved.
public struct TakenScans: Decodable, Sendable {
    public struct Refused: Decodable, Sendable {
        /// Of the scan.
        public let id: String
        public let code: String
    }

    public let scans: Int
    public let refused: [Refused]
}

/// The forms in the contract.
enum ScanForm {
    case app, system, device, data, rule, card, number

    // Compared by scalars, so that a mark on top of a letter or digit isn't overlooked.
    nonisolated(unsafe) private static let apps = #/[0-9]{1,5}(\.[0-9]{1,5}){0,3}( \([0-9]{1,10}(\.[0-9]{1,5}){0,2}\))?/#.matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) private static let systems = #/[0-9]{1,4}(\.[0-9]{1,4}){0,3}/#.matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) private static let devices = #/[A-Za-z]{1,20}[0-9]{1,3}(,[0-9]{1,3}|_[0-9]{1,3})?/#.matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) private static let datas = #/[a-z0-9]+(-[a-z0-9]+){0,5}\/[0-9]{1,8}/#.matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) private static let rules = #/[a-z][A-Za-z0-9]*/#.matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) private static let cards = #/[a-z]{2,3}(-[a-z0-9]{2,8})*\/(?!\.{1,2}$)[^\/;\\\s]{1,100}/#.matchingSemantics(.unicodeScalar)
    nonisolated(unsafe) private static let numbers =
        #/([A-Z]{1,4} ?)?[0-9]{1,3}[a-z]?(\/[A-Z]{0,4}[0-9]{1,3})?|[0-9]{1,3}\/[A-Z]{1,3}-P/#.matchingSemantics(.unicodeScalar)

    func fits(_ text: String) -> Bool {
        let length = text.unicodeScalars.count
        return switch self {
        case .app: length <= 40 && text.wholeMatch(of: Self.apps) != nil
        case .system: length <= 20 && text.wholeMatch(of: Self.systems) != nil
        case .device: length <= 30 && text.wholeMatch(of: Self.devices) != nil
        case .data: length <= 50 && text.wholeMatch(of: Self.datas) != nil
        case .rule: length <= 30 && text.wholeMatch(of: Self.rules) != nil
        case .card: length <= 120 && text.wholeMatch(of: Self.cards) != nil
        case .number: length <= 12 && text.wholeMatch(of: Self.numbers) != nil
        }
    }
}
