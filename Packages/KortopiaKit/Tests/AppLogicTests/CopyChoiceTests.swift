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
        #expect(choice.chosen?.ids == ["r1"] && choice.chosen?.version == "reverse")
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

    @Test func theChoiceFollowsTheLineWhenItsOldestCopyIsTakenAway() {
        // The line's copies, newest first; the oldest one is the line's id.
        var choice = CopyChoice(opened: "normal")
        choice.choose(line("normal", grading: psa("9"), ids: ["c1", "c2", "c3"]))
        // Another device has removed the oldest copy: the line goes on without it, behind a better graded one.
        let best = line("normal", grading: psa("10"), ids: ["h1"])
        let continuing = line("normal", grading: psa("9"), ids: ["c1", "c2"])
        #expect(choice.line(in: [best, continuing]) == continuing)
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
        #expect(page.choice.chosen?.ids == [line.id] && page.choice.chosen?.version == "normal")
        #expect(page.choice.line(in: page.lines) == line)
    }

    @Test func takingTheGradingAwayFromTheShownLineKeepsThePictureOnThatCopy() throws {
        // A PSA 10, a PSA 8 and an ungraded copy, opened without a version: the page shows the first graded, the PSA 10.
        let database = try gradingDatabase(), pineco = card(versions: ["normal"])
        try addCopy(database, pineco, "normal", "", nil)
        try addCopy(database, pineco, "normal", "", psa("8"))
        let ten = try addCopy(database, pineco, "normal", "", psa("10"))
        let page = CardCopies(portfolio: portfolio(database), card: SavedCard(pineco), opened: nil)
        let shown = try #require(page.choice.line(in: page.lines))
        #expect(shown.grading == psa("10"))
        // The grading is taken away from the line that is shown: the picture stays on that copy, now ungraded.
        #expect(page.grade(shown, nil))
        let now = try #require(page.choice.line(in: page.lines))
        #expect(now.grading == nil && now.copies.contains { $0.id == ten })
    }

    @Test func aChangeToOneCopyOfTheShownLineKeepsThePictureOnThatCopy() throws {
        // Two PSA 9 slabs without a number in one line, and an ungraded copy: the page shows the first graded line.
        let database = try gradingDatabase(), pineco = card(versions: ["normal", "reverse"])
        try addCopy(database, pineco, "normal", "", nil)
        try addCopy(database, pineco, "normal", "", psa("9"))
        let new = try addCopy(database, pineco, "normal", "", psa("9"))
        let page = CardCopies(portfolio: portfolio(database), card: SavedCard(pineco), opened: nil)
        let shown = try #require(page.choice.line(in: page.lines))
        #expect(shown.grading == psa("9") && shown.count == 2)
        // One of them is given the other version: the picture follows that copy's slab.
        #expect(page.change(shown, .one, .version("reverse")))
        let now = try #require(page.choice.line(in: page.lines))
        #expect(now.version == "reverse" && now.grading == psa("9") && now.copies.contains { $0.id == new })
    }

    @Test func aChangeToAnotherLineThanTheShownOneMovesNoPicture() throws {
        // The page shows the PSA 8; grading the ungraded copy as a PSA 10, which sorts before it, leaves the picture
        // where it was.
        let database = try gradingDatabase(), pineco = card(versions: ["normal"])
        try addCopy(database, pineco, "normal", "", nil)
        let eight = try addCopy(database, pineco, "normal", "", psa("8"))
        let page = CardCopies(portfolio: portfolio(database), card: SavedCard(pineco), opened: nil)
        let shown = try #require(page.choice.line(in: page.lines)), ungraded = try #require(page.lines.first { $0.grading == nil })
        #expect(shown.grading == psa("8"))
        #expect(page.grade(ungraded, psa("10")))
        let now = try #require(page.choice.line(in: page.lines))
        #expect(now.copies.contains { $0.id == eight } && now.grading == psa("8"))
    }

    @Test func addingOneToAnotherLineThanTheShownOneMovesNoPicture() throws {
        // Two PSA 9 slabs with a number each, so two lines, and the page shows the first. + on the second adds a slab
        // without a number, which sorts first: the picture still stays on the line that was shown.
        let database = try gradingDatabase(), pineco = card(versions: ["normal"])
        let first = try addCopy(database, pineco, "normal", "", psa("9", "0000000001"))
        try addCopy(database, pineco, "normal", "", psa("9", "0000000002"))
        let page = CardCopies(portfolio: portfolio(database), card: SavedCard(pineco), opened: nil)
        let shown = try #require(page.choice.line(in: page.lines))
        #expect(shown.grading == psa("9", "0000000001") && page.lines.count == 2)
        let second = try #require(page.lines.first { $0.id != shown.id })
        #expect(page.addOne(to: second))
        let now = try #require(page.choice.line(in: page.lines))
        #expect(now.copies.contains { $0.id == first } && now.grading == psa("9", "0000000001"))
    }

    @Test func movingAnotherLineIntoTheShownLinesVersionMovesNoPicture() throws {
        // A PSA 8 Normal is shown and there is a PSA 10 Reverse. Moving the PSA 10 to Normal, where it sorts before
        // the PSA 8, leaves the picture on the PSA 8.
        let database = try gradingDatabase(), pineco = card(versions: ["normal", "reverse"])
        let eight = try addCopy(database, pineco, "normal", "", psa("8"))
        try addCopy(database, pineco, "reverse", "", psa("10"))
        let page = CardCopies(portfolio: portfolio(database), card: SavedCard(pineco), opened: "normal")
        let shown = try #require(page.choice.line(in: page.lines))
        #expect(shown.grading == psa("8") && shown.version == "normal")
        let ten = try #require(page.lines.first { $0.version == "reverse" })
        #expect(page.change(ten, .all, .version("normal")))
        let now = try #require(page.choice.line(in: page.lines))
        #expect(now.copies.contains { $0.id == eight } && now.grading == psa("8") && now.version == "normal")
    }
}
