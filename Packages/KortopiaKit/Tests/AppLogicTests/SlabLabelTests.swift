import Foundation
import KortopiaKit
import Testing
@testable import KortopiaKit
@testable import AppLogic

struct SlabLabelTests {
    /// The companies with a design of their own.
    let designs: Set<String> = ["psa", "cgc", "bgs"]

    private func saved(_ name: String = "Pineco", number: String = "001/198", set: String = "Scarlet & Violet") -> SavedCard {
        SavedCard(id: "en/sv01-001", name: name, number: number, setID: "sv01", setName: set, versions: ["normal"])
    }

    private func label(_ grading: Grading, releaseDate: String? = nil, card: SavedCard? = nil, designs: Set<String>? = nil) -> SlabLabel {
        SlabLabel.label(card: card ?? saved(), releaseDate: releaseDate, grading: grading, list: gradingList, designs: designs ?? self.designs)
    }

    @Test func knownCompanyAndGrade() {
        let slab = label(psa("9", "00012345"), releaseDate: "2023-03-31")
        #expect(slab.design == "psa")
        #expect(slab.company == "PSA" && slab.grade == "9" && slab.gradeTitle == "Mint")
        #expect(slab.name == "Pineco" && slab.set == "Scarlet & Violet" && slab.number == "001/198")
        #expect(slab.year == "2023")
        #expect(slab.cert == "00012345")
        #expect(slab.page?.absoluteString == "https://www.psacard.com/cert/00012345")
        #expect(slab.page?.absoluteString.contains("00012345") == true)
    }

    @Test func unknownCompany() {
        let slab = label(Grading(company: "moss", grade: "11"))
        #expect(slab.design == nil)
        #expect(slab.company == "moss" && slab.grade == "11" && slab.gradeTitle == nil)
        #expect(slab.cert == nil && slab.page == nil)
    }

    @Test func knownCompanyWithUnknownGrade() {
        let slab = label(psa("11"))
        #expect(slab.design == nil)
        #expect(slab.company == "PSA" && slab.grade == "11" && slab.gradeTitle == nil)
    }

    @Test func noDesignOfItsOwn() {
        #expect(label(psa(), designs: []).design == nil)
        #expect(label(cgc(), designs: ["psa"]).design == nil)
        #expect(label(psa(), designs: ["psa"]).design == "psa")
        // A design is never guessed for a company the list doesn't know.
        #expect(label(Grading(company: "moss", grade: "11"), designs: ["moss"]).design == nil)
    }

    @Test func theYearComesFromTheSetsReleaseDate() {
        #expect(label(psa(), releaseDate: "2023-03-31").year == "2023")
        #expect(label(psa(), releaseDate: "2023").year == "2023")
        // No year when the set has no release date, or one that isn't a year.
        #expect(label(psa(), releaseDate: nil).year == nil)
        #expect(label(psa(), releaseDate: "").year == nil)
        #expect(label(psa(), releaseDate: "unknown").year == nil)
        #expect(label(psa(), releaseDate: "23-03-31").year == nil)
    }

    @Test func noNumber() {
        let slab = label(psa("9"))
        #expect(slab.cert == nil && slab.page == nil)
    }

    @Test func namesAreCarriedThrough() {
        let japanese = label(psa(), card: saved("テストカード", set: "テストのセット"))
        #expect(japanese.name == "テストカード" && japanese.set == "テストのセット")
        let long = String(repeating: "A Very Long Card Name ", count: 20)
        #expect(label(psa(), card: saved(long)).name == long)
    }

    @Test func theNumberIsNeverPrinted() {
        let slab = label(psa("9", "00012345"))
        #expect(String(describing: slab) == "PSA 9 (with a number)")
        #expect(!String(describing: slab).contains("00012345"))
        #expect(!String(reflecting: slab).contains("00012345"))
        // The mirror leaves the number out too, and the page that has it in its address.
        let printed = Mirror(reflecting: slab).children.map { "\($0.value)" }.joined(separator: " ")
        #expect(!printed.contains("00012345"))
        #expect(!slab.customMirror.children.contains { $0.label == "cert" || $0.label == "page" })
        // Without a number there is no mark either.
        #expect(String(describing: label(psa("9"))) == "PSA 9")
    }

    @Test func releaseDateOfASet() throws {
        let catalog = Catalog.inMemory()
        try catalog.store(CatalogSet(id: "en/sv01", name: "Scarlet & Violet", releaseDate: "2023-03-31", official: 198, cards: []))
        try catalog.store(CatalogSet(id: "en/sv02", name: "Paldea Evolved", releaseDate: nil, official: 0, cards: []))
        #expect(catalog.releaseDate(ofSet: "en/sv01") == "2023-03-31")
        #expect(catalog.releaseDate(ofSet: "en/sv02") == nil)
        #expect(catalog.releaseDate(ofSet: "en/unknown") == nil)
    }
}
