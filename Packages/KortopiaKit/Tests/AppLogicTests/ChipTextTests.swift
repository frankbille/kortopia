import Foundation
import KortopiaKit
import Testing
@testable import KortopiaKit
@testable import AppLogic

/// A copy with the id set, for a line built by hand.
private func copy(_ id: String, _ condition: String = "", _ grading: Grading? = nil) -> PortfolioCopy {
    PortfolioCopy(id: id, addedAt: Date(timeIntervalSince1970: 0), condition: condition, grading: grading, row: 0)
}

/// A line of copies, newest first. A graded line has no condition of its own.
private func line(_ version: String, _ condition: String = "", grading: Grading? = nil, ids: [String]) -> CopyLine {
    CopyLine(cardID: "en/sv01-001", version: version, condition: grading == nil ? condition : "", grading: grading,
             copies: ids.map { copy($0, condition, grading) })
}

struct ChipTextTests {
    @Test func twoSlabsOfTheSameGradeAreToldApartByTheirNumbers() {
        let one = line("normal", grading: psa("9", "00001"), ids: ["c1"])
        let two = line("normal", grading: psa("9", "00002"), ids: ["c2"])
        let lines = [one, two], names = VersionName.names(["normal"])
        let first = ChipText.label(for: one, in: lines, names: names, gradings: gradingList)
        let second = ChipText.label(for: two, in: lines, names: names, gradings: gradingList)
        #expect(first != second)
        #expect(first.contains("00001") && second.contains("00002"))
    }

    @Test func twoSlabsOfTheSameGradeWithoutNumbersAreToldApartByTheirPlace() {
        let one = line("normal", grading: psa("9"), ids: ["c1"])
        let two = line("normal", grading: psa("9"), ids: ["c2"])
        let lines = [one, two], names = VersionName.names(["normal"])
        // In the tests a localized key is its own English text.
        #expect(ChipText.label(for: one, in: lines, names: names, gradings: gradingList) == "PSA 9, 1 of 2")
        #expect(ChipText.label(for: two, in: lines, names: names, gradings: gradingList) == "PSA 9, 2 of 2")
    }

    @Test func oneSlabWithoutANumberHasNoPlace() {
        let only = line("normal", grading: psa("9"), ids: ["c1"])
        #expect(ChipText.label(for: only, in: [only], names: VersionName.names(["normal"]), gradings: gradingList) == "PSA 9")
    }

    @Test func aNormalAndAReverseInTheSameConditionAreToldApartByTheirVersion() {
        let normal = line("normal", "near-mint", ids: ["c1"])
        let reverse = line("reverse", "near-mint", ids: ["c2"])
        let lines = [normal, reverse], names = VersionName.names(["normal", "reverse"])
        let first = ChipText.label(for: normal, in: lines, names: names, gradings: gradingList)
        let second = ChipText.label(for: reverse, in: lines, names: names, gradings: gradingList)
        #expect(first != second)
        #expect(first.contains("Normal") && second.contains("Reverse"))
        #expect(first.contains("Near Mint") && second.contains("Near Mint"))
    }

    @Test func twoConditionsOfOneVersionAreToldApartByTheConditionAlone() {
        let mint = line("normal", "mint", ids: ["c1"])
        let played = line("normal", "played", ids: ["c2"])
        let lines = [mint, played], names = VersionName.names(["normal"])
        let first = ChipText.label(for: mint, in: lines, names: names, gradings: gradingList)
        let second = ChipText.label(for: played, in: lines, names: names, gradings: gradingList)
        #expect(first != second)
        #expect(!first.contains("Normal") && !second.contains("Normal"))
        #expect(first == "Mint" && second == "Played")
    }

    @Test func aGradedLabelHasTheGradingsName() {
        let graded = line("reverse", grading: cgc("pristine-10", "0000000000"), ids: ["c1"])
        let normal = line("normal", "near-mint", ids: ["c2"])
        let lines = [graded, normal], names = VersionName.names(["normal", "reverse"])
        let label = ChipText.label(for: graded, in: lines, names: names, gradings: gradingList)
        #expect(label.contains("CGC Pristine 10"))
        #expect(label.contains("Reverse"))
    }
}
