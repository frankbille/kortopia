import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import KortopiaKit
@testable import AppLogic

struct GradingLists {
    @Test func namesAndTitles() {
        #expect(gradingList.name(psa()) == "PSA 9")
        #expect(gradingList.name(cgc()) == "CGC Pristine 10")
        #expect(gradingList.name(psa("authentic", "00000000")) == "PSA Authentic")
        #expect(gradingList.name(psa("11")) == "PSA 11")
        #expect(gradingList.name(Grading(company: "moss", grade: "11")) == "moss 11")
        #expect(gradingList.title(psa("10")) == "Gem Mint")
        #expect(gradingList.title(psa("8.5")) == nil && gradingList.title(psa("11")) == nil)
        #expect(gradingList.isKnown(psa()) && !gradingList.isKnown(psa("11")) && !gradingList.isKnown(Grading(company: "moss", grade: "9")))
        #expect(gradingList["tag"]?.name == "TAG" && gradingList["moss"] == nil)
    }

    @Test func theOrderIsTheListsAndUnknownComesLast() {
        let ordered = [psa("10"), psa("9"), psa("9", "00001"), psa("9", "00002"), psa("authentic"), psa("11"), psa("12"),
                       cgc("pristine-10"), cgc("10"), Grading(company: "aaa", grade: "1"), Grading(company: "moss", grade: "11")]
        #expect(ordered.reversed().sorted(by: gradingList.isBefore) == ordered)
        #expect(ordered.allSatisfy { !gradingList.isBefore($0, $0) })
    }

    @Test func thePageHasTheNumberInIt() {
        #expect(gradingList.page(psa("9", "00012345"))?.absoluteString == "https://www.psacard.com/cert/00012345")
        #expect(gradingList.page(cgc("10", "0000000000"))?.absoluteString == "https://www.cgccards.com/certlookup/0000000000/")
        #expect(gradingList.page(Grading(company: "bgs", grade: "9", number: "000000"))?.absoluteString
            == "https://www.beckett.com/grading/card-lookup?item_type=BGS&item_id=000000")
        for none in [psa(), psa("9", "abc"), psa("9", "../12345"), Grading(company: "moss", grade: "9", number: "00000")] {
            #expect(gradingList.page(none) == nil)
        }
    }

    private func company(_ pattern: String = "^.+$", page: String?) -> GradingCompany {
        GradingCompany(code: "moss", name: "Moss", numberPattern: pattern, numberExample: "M-0", page: page, grades: [])
    }

    @Test func onlyHttpsAndEncoded() {
        let number = Grading(company: "moss", grade: "1", number: "A/B?C#1")
        #expect(GradingList(companies: [company(page: "https://moss.example/c/{number}")]).page(number)?.absoluteString
            == "https://moss.example/c/A%2FB%3FC%231")
        for page in ["http://moss.example/{number}", "moss://{number}", "moss.example/{number}", nil] {
            #expect(GradingList(companies: [company(page: page)]).page(number) == nil)
        }
    }

    @Test func numbers() {
        #expect(GradingCompany.clean(" 00 12\t34\n5\u{a0}6 ") == "00123456")
        #expect(GradingCompany.clean("a1b i") == "A1BI")
        let psa = gradingList["psa"]!, tag = gradingList["tag"]!
        #expect(psa.accepts("00000") && psa.accepts(" 000 00 ") && tag.accepts("a0000000"))
        for wrong in ["", "0000", "00000000000", "0000a", "x00000", "00000x", "００００００", "٠٠٠٠٠٠", "00000-"] {
            #expect(!psa.accepts(wrong), "\(wrong)")
        }
        // All of it, also when the pattern doesn't say so.
        #expect(!company("[0-9]{3}", page: nil).accepts("0000") && company("[0-9]{3}", page: nil).accepts("000"))
        #expect(!company("([", page: nil).accepts("000"))
        #expect(psa.onlyDigits && !tag.onlyDigits)
    }

    @Test func theUsualCompany() throws {
        let database = try gradingDatabase(), one = card(), two = card("sv01-002")
        try addCopy(database, one)
        #expect(gradingList.usual(in: try database.entries()) == nil)
        try addCopy(database, one, "normal", "", cgc())
        try addCopy(database, two, "normal", "", psa())
        // As many: the first in the list.
        #expect(gradingList.usual(in: try database.entries()) == "psa")
        try addCopy(database, two, "reverse", "", cgc("9"))
        #expect(gradingList.usual(in: try database.entries()) == "cgc")
        for _ in 0..<5 { try addCopy(database, two, "normal", "", Grading(company: "moss", grade: "1")) }
        #expect(gradingList.usual(in: try database.entries()) == "cgc")
    }

    @Test func badgesAndWhatIsSaid() throws {
        func copies(_ gradings: [Grading?]) throws -> [PortfolioCopy] {
            let database = try gradingDatabase()
            for grading in gradings { try addCopy(database, card(), "normal", "played", grading) }
            return try database.entries().flatMap(\.copies)
        }
        func badge(_ gradings: Grading?...) throws -> String? { gradingList.badge(try copies(gradings)) }
        #expect(try badge() == nil && badge(nil, nil) == nil)
        #expect(try badge(psa()) == "PSA 9")
        #expect(try badge(psa("9", "00001"), psa("9", "00002")) == "2\u{A0}×\u{A0}PSA\u{A0}9")
        #expect(try badge(psa(), nil) == "1\u{A0}×\u{A0}PSA\u{A0}9")
        #expect(try badge(cgc(), psa()) == "1\u{A0}×\u{A0}PSA\u{A0}9, 1\u{A0}×\u{A0}CGC\u{A0}Pristine\u{A0}10")
        #expect(try badge(cgc(), psa(), psa("10"), nil, psa()) == "4 graded")
        #expect(try gradingList.counted(copies([cgc(), psa("9", "00001"), nil, psa()])) == ["2 PSA 9", "1 CGC Pristine 10"])
    }

    @Test func kindsForVoiceOver() throws {
        let database = try gradingDatabase()
        try addCopy(database, card(), "normal", "")
        #expect(CopyText.kinds(try database.entries()[0].copies, gradingList) == nil)
        try addCopy(database, card(), "normal", "poor", psa())
        #expect(CopyText.kinds(try database.entries()[0].copies, gradingList) == "1 PSA 9, 1 not set")
        try addCopy(database, card(), "normal", "near-mint")
        try addCopy(database, card(), "normal", "near-mint")
        let copies = try database.entries()[0].copies
        #expect(CopyText.kinds(copies, gradingList) == "1 PSA 9, 2 Near Mint, 1 not set")
        // A slab's condition is in none of the others.
        #expect(CardCondition.summary(copies) == "2 Near Mint, 1 not set" && CardCondition.shortSummary(copies) == "NM/–")
        let slab = copies.filter { $0.grading != nil }
        #expect(CardCondition.counts(slab).isEmpty && CardCondition.shortSummary(slab) == nil)
        #expect(CopyText.kinds(slab, gradingList) == "1 PSA 9")
    }
}
