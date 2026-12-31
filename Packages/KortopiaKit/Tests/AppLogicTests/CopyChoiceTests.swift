import CardScanner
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

struct CopyChoiceTests {
    @Test func theOpenedVersionsLineIsShownAlsoWhenAnotherOneIsGraded() {
        let normal = line("normal", "near-mint", ids: ["n1"])
        let graded = line("reverse", grading: psa("9"), ids: ["r1"])
        let choice = CopyChoice(opened: "normal")
        #expect(choice.line(in: [normal, graded]) == normal)
        // Wherever in the order its line is.
        #expect(choice.line(in: [graded, normal]) == normal)
    }

    @Test func noOpenedVersionShowsTheFirstGradedLineElseTheFirst() {
        let normal = line("normal", "near-mint", ids: ["n1"])
        let played = line("normal", "played", ids: ["n2"])
        let graded = line("reverse", grading: psa("9"), ids: ["r1"])
        let choice = CopyChoice(opened: nil)
        #expect(choice.line(in: [normal, graded]) == graded)
        #expect(choice.line(in: [normal, played]) == normal)
        #expect(choice.line(in: []) == nil)
    }

    @Test func anOpenedVersionWithoutLinesShowsTheFirstGradedLineElseTheFirst() {
        let normal = line("normal", "near-mint", ids: ["n1"])
        let played = line("normal", "played", ids: ["n2"])
        let graded = line("reverse", grading: psa("9"), ids: ["r1"])
        let choice = CopyChoice(opened: "holo")
        #expect(choice.line(in: [normal, graded]) == graded)
        #expect(choice.line(in: [normal, played]) == normal)
    }

    @Test func aLineChosenOnAChipIsShown() {
        let normal = line("normal", "near-mint", ids: ["n1"])
        let graded = line("reverse", grading: psa("9"), ids: ["r1"])
        var choice = CopyChoice(opened: "normal")
        choice.choose(graded)
        #expect(choice.chosen?.id == "r1" && choice.chosen?.version == "reverse")
        #expect(choice.line(in: [normal, graded]) == graded)
        choice.choose(normal)
        #expect(choice.line(in: [graded, normal]) == normal)
    }

    @Test func theChoiceFollowsTheCopyWhenItsLineHasMergedIntoAnother() {
        // The grading was taken away: the copy sits in an ungraded condition line now, whose oldest copy is another one.
        var choice = CopyChoice(opened: "normal")
        choice.choose(line("normal", grading: psa("9"), ids: ["c1"]))
        let merged = line("normal", "near-mint", ids: ["c1", "c0"])
        #expect(merged.id == "c0")
        let reverse = line("reverse", "played", ids: ["r1"])
        #expect(choice.line(in: [reverse, merged]) == merged)
    }

    @Test func aChosenCopyThatIsGoneFallsBackToItsVersionThenTheOpenedOne() {
        var choice = CopyChoice(opened: "normal")
        choice.choose(line("reverse", grading: psa("9"), ids: ["c1"]))
        let normal = line("normal", "near-mint", ids: ["n1"])
        // The copy is gone, its version still has another line: the first line of that version.
        let reverse = line("reverse", "played", ids: ["r1"])
        #expect(choice.line(in: [normal, reverse]) == reverse)
        // The version is gone too: the first line of the opened version.
        #expect(choice.line(in: [normal]) == normal)
        // The opened version is gone as well: the first graded line, else the first.
        let graded = line("holo", grading: psa("8"), ids: ["h1"])
        let holo = line("holo", "mint", ids: ["h2"])
        #expect(choice.line(in: [graded, holo]) == graded)
        #expect(choice.line(in: [holo]) == holo)
        // With no opened version either.
        var none = CopyChoice(opened: nil)
        none.choose(line("reverse", grading: psa("9"), ids: ["c1"]))
        #expect(none.line(in: [graded, holo]) == graded)
        #expect(none.line(in: [holo, normal]) == holo)
    }

    @Test func chipsAreShownForSeveralLinesWithOneOfThemGraded() {
        let choice = CopyChoice(opened: nil)
        let normal = line("normal", "near-mint", ids: ["n1"])
        let played = line("normal", "played", ids: ["n2"])
        let graded = line("reverse", grading: psa("9"), ids: ["r1"])
        #expect(!choice.showsChips(in: []))
        #expect(!choice.showsChips(in: [normal]))
        #expect(!choice.showsChips(in: [normal, played]))
        #expect(choice.showsChips(in: [normal, graded]))
    }
}

struct CardCopiesChoiceTests {
    @Test func thePageHoldsTheChoiceAndReadsTheSetsReleaseDate() throws {
        let catalog = Catalog.inMemory()
        try catalog.store(CatalogSet(id: "en/sv01", name: "Scarlet & Violet", releaseDate: "2023-03-31", official: 198, cards: []))
        let owned = portfolio(catalog: catalog), pineco = card(versions: ["normal", "reverse"])
        owned.add(pineco, version: "normal")
        let page = CardCopies(portfolio: owned, card: SavedCard(pineco), opened: "normal")
        #expect(page.choice.opened == "normal" && page.choice.chosen == nil)
        #expect(page.releaseDate == "2023-03-31")
        let line = page.lines[0]
        page.choose(line)
        #expect(page.choice.chosen?.id == line.id && page.choice.chosen?.version == "normal")
        #expect(page.choice.line(in: page.lines) == line)
    }
}
