import Foundation
import KortopiaKit
import Observation

/// The sheet where the grading of one copy is chosen. Nothing is saved from here.
@Observable
final class GradingDraft {
    let original: Grading?
    private(set) var company: String?
    private(set) var grade: String?
    /// As typed.
    var number: String
    @ObservationIgnored private let portfolio: Portfolio
    @ObservationIgnored private let copy: String

    init(portfolio: Portfolio, copy: String, grading: Grading?) {
        self.portfolio = portfolio
        self.copy = copy
        original = grading
        company = grading?.company ?? portfolio.gradings.usual(in: portfolio.entries)
        grade = grading?.grade
        number = grading?.number ?? ""
    }

    /// A grade belongs to its company, so another company has none yet. The number is the user's typing, and stays.
    func choose(company code: String) {
        guard code != company else { return }
        company = code
        grade = code == original?.company ? original?.grade : nil
    }

    func choose(grade code: String) { grade = code }

    /// Those of the list, and the copy's own if it isn't there.
    var companies: [GradingCompany] {
        let listed = portfolio.gradings.companies
        guard let own = original?.company, portfolio.gradings[own] == nil else { return listed }
        return listed + [GradingCompany(code: own, name: own, numberPattern: "", numberExample: "", grades: [])]
    }

    /// Those of the chosen company, and the copy's own if it isn't among them.
    var grades: [GradingCompany.Grade] {
        guard let company else { return [] }
        let listed = portfolio.gradings[company]?.grades ?? []
        guard let original, original.company == company, !listed.contains(where: { $0.code == original.grade }) else { return listed }
        return listed + [GradingCompany.Grade(code: original.grade, name: original.grade)]
    }

    var cleaned: String { GradingCompany.clean(number) }

    /// Nothing is said about a company that isn't in the list: what its numbers look like isn't known.
    var numberIsWrong: Bool {
        guard !cleaned.isEmpty, let chosen = company.flatMap({ portfolio.gradings[$0] }) else { return false }
        return !chosen.accepts(cleaned)
    }

    /// Another copy with this number from this company.
    var duplicate: PortfolioEntry? {
        let number = cleaned
        guard let company, !number.isEmpty else { return nil }
        return portfolio.entries.first { entry in
            entry.copies.contains { $0.id != copy && $0.grading?.company == company && $0.grading?.number == number }
        }
    }

    /// What would be saved. Nil while something is missing or wrong: the server refuses what isn't in the list.
    var result: Grading? {
        guard let company, let grade, !numberIsWrong else { return nil }
        let grading = Grading(company: company, grade: grade, number: cleaned)
        return portfolio.gradings.isKnown(grading) ? grading : nil
    }

    var canSave: Bool { result != nil && result != original }

    /// What was read from the label.
    func take(_ found: LabelCode.Found) {
        number = found.number
        if let company = found.company { choose(company: company) }
    }
}
