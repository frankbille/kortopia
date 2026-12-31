import Foundation
import KortopiaKit

/// The companies that grade cards, as the server has them. Their names and grades are what is printed on the label, and are never translated.
struct GradingList: Equatable {
    var companies: [GradingCompany] = []

    subscript(code: String) -> GradingCompany? { companies.first { $0.code == code } }

    /// "PSA 9". A code that isn't in the list is shown as it is.
    func name(_ grading: Grading) -> String {
        let company = self[grading.company]
        return "\(company?.name ?? grading.company) \(company?.grade(grading.grade)?.name ?? grading.grade)"
    }

    /// The company's own words for the grade, such as "Gem Mint".
    func title(_ grading: Grading) -> String? { self[grading.company]?.grade(grading.grade)?.title }

    func isKnown(_ grading: Grading) -> Bool { self[grading.company]?.grade(grading.grade) != nil }

    /// By the order of the list, as "10" is not the same place at every company. What isn't in it comes last.
    func isBefore(_ a: Grading, _ b: Grading) -> Bool {
        func place(_ grading: Grading) -> (Int, String, Int, String) {
            let company = companies.firstIndex { $0.code == grading.company }
            let grade = company.flatMap { companies[$0].grades.firstIndex { $0.code == grading.grade } }
            return (company ?? companies.count, grading.company, grade ?? .max, grading.grade)
        }
        let first = place(a), second = place(b)
        return first == second ? (a.number ?? "") < (b.number ?? "") : first < second
    }

    /// Where the number can be looked up. Only ever https, and only with a number that the company could have given.
    func page(_ grading: Grading) -> URL? {
        guard let number = grading.number, let company = self[grading.company], let page = company.page, company.accepts(number),
              let encoded = GradingCompany.clean(number).addingPercentEncoding(withAllowedCharacters: Self.unreserved),
              let url = URL(string: page.replacingOccurrences(of: "{number}", with: encoded)), url.scheme?.lowercased() == "https"
        else { return nil }
        return url
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// The company that most graded copies are from. Of those with as many, the first in the list.
    func usual(in entries: [PortfolioEntry]) -> String? {
        var counts: [String: Int] = [:]
        for entry in entries {
            for copy in entry.copies {
                if let company = copy.grading?.company { counts[company, default: 0] += 1 }
            }
        }
        let most = companies.compactMap { counts[$0.code] }.max()
        return most.flatMap { most in companies.first { counts[$0.code] == most }?.code }
    }

    /// For a tile: what of these copies is graded. Nil: none of them.
    func badge(_ copies: [PortfolioCopy]) -> String? {
        let kinds = kinds(copies)
        if kinds.isEmpty { return nil }
        if kinds.count > 2 { return String(localized: "\(kinds.reduce(0) { $0 + $1.count }) graded") }
        if copies.count == 1 { return name(kinds[0].grading) }
        // Broken between two grades and not within one.
        return kinds.map { "\($0.count) × \(name($0.grading))".replacing(" ", with: "\u{A0}") }.joined(separator: ", ")
    }

    /// "1 PSA 9" for each grade, for VoiceOver.
    func counted(_ copies: [PortfolioCopy]) -> [String] { kinds(copies).map { "\($0.count) \(name($0.grading))" } }

    /// The grades of these copies, whichever slabs they are, in the list's order.
    private func kinds(_ copies: [PortfolioCopy]) -> [(grading: Grading, count: Int)] {
        Dictionary(grouping: copies.compactMap { $0.grading?.withoutNumber }, by: \.self).map { ($0.key, $0.value.count) }
            .sorted { isBefore($0.0, $1.0) }
    }
}

extension GradingCompany {
    /// A number as it is saved: without spaces, and in capitals.
    static func clean(_ typed: String) -> String {
        typed.filter { !$0.isWhitespace }.uppercased(with: Locale(identifier: "en_US_POSIX"))
    }

    /// All of the number has to match. A pattern that can't be read accepts nothing, as the server would refuse it.
    func accepts(_ number: String) -> Bool {
        let number = Self.clean(number)
        // Only ASCII: digits of other scripts are not what the server takes.
        guard number.allSatisfy(\.isASCII), let pattern = try? Regex(numberPattern) else { return false }
        return number.wholeMatch(of: pattern) != nil
    }

    /// Then a keyboard with digits is enough.
    var onlyDigits: Bool { !numberExample.isEmpty && numberExample.allSatisfy { $0.isASCII && $0.isNumber } }
}
