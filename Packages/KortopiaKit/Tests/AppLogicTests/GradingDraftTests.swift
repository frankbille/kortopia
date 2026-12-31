import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import KortopiaKit
@testable import AppLogic

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee")

struct GradingDrafts {
    private func draft(_ grading: Grading? = nil, others: [Grading] = []) throws -> (Portfolio, GradingDraft, String) {
        let database = try gradingDatabase()
        for other in others { try addCopy(database, eevee, "normal", "", other) }
        let id = try addCopy(database, pineco, "normal", "good", grading)
        let owned = portfolio(database)
        return (owned, GradingDraft(portfolio: owned, copy: id, grading: grading), id)
    }

    @Test func emptyWithoutGradedCards() throws {
        let (_, draft, _) = try draft()
        #expect(draft.company == nil && draft.grade == nil && draft.number == "" && draft.grades.isEmpty)
        #expect(draft.companies == SampleData.gradingCompanies)
        #expect(draft.result == nil && !draft.canSave && !draft.numberIsWrong)
    }

    @Test func theUsualCompanyIsPreselected() throws {
        let (_, draft, _) = try draft(others: [cgc()])
        #expect(draft.company == "cgc" && draft.grade == nil)
        draft.choose(grade: "9")
        #expect(draft.result == cgc("9") && draft.canSave)
    }

    @Test func theCopysOwnAndWhatMayBeSaved() throws {
        let (_, draft, _) = try draft(psa("9", "00012345"), others: [cgc(), cgc()])
        #expect(draft.company == "psa" && draft.grade == "9" && draft.number == "00012345")
        #expect(draft.result == psa("9", "00012345") && !draft.canSave)
        draft.number = "12"
        #expect(draft.numberIsWrong && draft.result == nil && !draft.canSave)
        draft.number = " "
        #expect(!draft.numberIsWrong && draft.result == psa("9") && draft.canSave)
        draft.number = "000 54321"
        #expect(draft.cleaned == "00054321" && draft.result == psa("9", "00054321") && draft.canSave)
    }

    @Test func aGradeBelongsToItsCompany() throws {
        let (_, draft, _) = try draft(psa("9", "0000012345"))
        draft.choose(company: "cgc")
        #expect(draft.grade == nil && draft.number == "0000012345" && draft.result == nil)
        draft.choose(grade: "10")
        draft.choose(company: "cgc")
        #expect(draft.grade == "10" && draft.canSave)
        draft.choose(company: "psa")
        #expect(draft.grade == "9" && !draft.canSave)
    }

    @Test func whatTheListDoesNotHave() throws {
        let unknown = Grading(company: "moss", grade: "11", number: "x-1")
        let (_, draft, _) = try draft(unknown)
        #expect(draft.companies.last?.name == "moss" && draft.companies.count == SampleData.gradingCompanies.count + 1)
        #expect(draft.grades.map(\.name) == ["11"] && draft.number == "x-1")
        #expect(!draft.numberIsWrong && draft.result == nil && !draft.canSave)

        let (_, newer, _) = try self.draft(psa("11"))
        #expect(newer.grades.last?.code == "11" && newer.grades.count == gradingList["psa"]!.grades.count + 1)
        #expect(newer.result == nil)
        newer.choose(grade: "10")
        #expect(newer.canSave)
        newer.choose(company: "cgc")
        #expect(!newer.grades.contains { $0.code == "11" })
    }

    @Test func theSameNumberAtTheSameCompany() throws {
        let (owned, draft, id) = try draft(psa("9", "00000001"), others: [psa("10", "00000002"), cgc("10", "0000000003")])
        #expect(draft.duplicate == nil) // only itself
        draft.number = "0000 0002"
        #expect(draft.duplicate?.card.id == eevee.id)
        #expect(draft.canSave) // only a warning
        draft.number = "0000000003"
        #expect(draft.duplicate == nil)
        draft.choose(company: "cgc")
        #expect(draft.duplicate?.card.id == eevee.id && owned.copy(id) != nil)
        draft.number = ""
        #expect(draft.duplicate == nil)
    }

    @Test func whatWasReadFromTheLabel() throws {
        let (_, draft, _) = try draft(psa("9"))
        draft.take(.init(company: nil, number: "00012345"))
        #expect(draft.company == "psa" && draft.number == "00012345" && draft.grade == "9")
        draft.take(.init(company: "tag", number: "A0000001"))
        #expect(draft.company == "tag" && draft.grade == nil && draft.number == "A0000001")
    }
}
