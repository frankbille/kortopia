import Foundation
import KortopiaKit

/// How worn a card is, best first, in Cardmarket's steps. The raw values are saved on the server and read by later versions: never change them.
enum CardCondition: String, CaseIterable {
    case mint, nearMint = "near-mint", excellent, good, lightPlayed = "light-played", played, poor

    /// Collectors' own terms: they are not translated.
    var name: String {
        switch self {
        case .mint: "Mint"
        case .nearMint: "Near Mint"
        case .excellent: "Excellent"
        case .good: "Good"
        case .lightPlayed: "Light Played"
        case .played: "Played"
        case .poor: "Poor"
        }
    }

    var short: String {
        switch self {
        case .mint: "MT"
        case .nearMint: "NM"
        case .excellent: "EX"
        case .good: "GD"
        case .lightPlayed: "LP"
        case .played: "PL"
        case .poor: "PO"
        }
    }

    /// A code that this version doesn't know is shown as its words.
    static func name(_ code: String) -> String {
        if code.isEmpty { return String(localized: "Not set") }
        return CardCondition(rawValue: code)?.name ?? code.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    static func short(_ code: String) -> String { code.isEmpty ? "–" : CardCondition(rawValue: code)?.short ?? name(code) }

    struct Count: Equatable {
        let code: String
        let count: Int
    }

    /// Each different one once: the known best first, then unknown ones by their code, not set last. Graded copies are left out: their
    /// condition doesn't count.
    static func counts(_ copies: [PortfolioCopy]) -> [Count] {
        func place(_ code: String) -> (Int, String) {
            (code.isEmpty ? allCases.count + 1 : CardCondition(rawValue: code).flatMap(allCases.firstIndex) ?? allCases.count, code)
        }
        return Dictionary(grouping: copies.filter { $0.grading == nil }, by: \.condition).map { Count(code: $0.key, count: $0.value.count) }.sorted { place($0.code) < place($1.code) }
    }

    /// "Near Mint" when all are alike, else "2 Near Mint, 1 Played, 1 not set".
    static func summary(_ copies: [PortfolioCopy]) -> String {
        let counts = counts(copies)
        if counts.count == 1 { return name(counts[0].code) }
        return counts.map(counted).joined(separator: ", ")
    }

    /// "2 Near Mint" or "1 not set": one condition among several copies.
    static func counted(_ each: Count) -> String {
        each.code.isEmpty ? String(localized: "\(each.count) not set") : "\(each.count) \(name(each.code))"
    }

    /// For where there is little room, such as "NM" or "NM/PL/–". Nil when none is set.
    static func shortSummary(_ copies: [PortfolioCopy]) -> String? {
        let codes = counts(copies).map(\.code)
        guard codes.contains(where: { !$0.isEmpty }) else { return nil }
        return (codes.count > 3 ? codes.prefix(2).map(short) + ["…"] : codes.map(short)).joined(separator: "/")
    }
}
