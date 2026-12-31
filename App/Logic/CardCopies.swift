import Foundation
import KortopiaKit
import Observation

/// The card's page: our copies of one card, whatever their version, and what the user does to them.
@Observable
final class CardCopies {
    let portfolio: Portfolio
    /// As when it was opened: the page has its card also when no copy is left.
    let card: SavedCard
    /// Something was to be done to a copy that isn't as it was shown. "Your portfolio has just changed".
    private(set) var changedElsewhere = false
    /// Which line's picture is shown: chosen on a chip, or kept on the line that was shown when a change is saved.
    private(set) var choice: CopyChoice
    @ObservationIgnored private let opened: String?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var movedAt: Date?
    /// The lines after what was done here last.
    @ObservationIgnored private var mine: [CopyLine] = []
    /// Read once, when it is asked for: the page is made anew each time the screen behind it is.
    @ObservationIgnored private lazy var listed = portfolio.catalog.card(card.id)?.versions ?? []
    /// The set's release date, for the year on the label. Read once, when it is asked for.
    @ObservationIgnored private(set) lazy var releaseDate: String? = portfolio.catalog.releaseDate(ofSet: card.setKey)

    init(portfolio: Portfolio, card: SavedCard, opened version: String?, now: @escaping () -> Date = Date.init) {
        self.portfolio = portfolio
        self.card = card
        opened = version
        choice = CopyChoice(opened: version)
        self.now = now
    }

    var lines: [CopyLine] { portfolio.lines(of: card.id, first: opened, order: versions) }
    var versions: [String] { portfolio.versions(of: card, listed: listed) }

    /// The line whose picture is shown, as the choice resolves it now.
    private var shownLine: CopyLine? { choice.line(in: lines) }

    /// Keeps the picture where it was after a saved change: on the line that was shown before it, so that a change to
    /// another line moves nothing. Only when the change was made to one copy of that very line is the choice that
    /// copy, so that the picture follows it into another line. `changed` is that copy's line as it was before the
    /// change, nil when no one copy of one line was changed or that copy is gone; `shown` is the line that was shown.
    private func keepShown(changed: CopyLine?, saved: Bool, shown: CopyLine?) {
        guard saved, let shown else { return }
        if let changed, changed.id == shown.id, let copy = changed.copies.first {
            choice.choose(copyID: copy.id, version: changed.version)
        } else {
            choice.choose(shown)
        }
    }

    var names: [String: String] {
        VersionName.names(Portfolio.unique(versions + (portfolio.prices[card.id]?.prices.map(\.version) ?? [])))
    }

    func noted() { changedElsewhere = false }

    /// Shows the line of a chip under the picture.
    func choose(_ line: CopyLine) { choice.choose(line) }

    /// After they were drawn. When another line may have come under the finger, or another device has changed one, taps on a count do nothing for a moment.
    func changed(_ old: [CopyLine], _ new: [CopyLine]) {
        if new != mine || old.map(\.id) != new.map(\.id) { movedAt = now() }
    }

    private var paused: Bool { movedAt.map { (0..<ScanModel.pause).contains(now().timeIntervalSince($0)) } ?? false }

    @discardableResult
    func addOne(to line: CopyLine) -> Bool {
        guard !paused else { return false }
        let shown = shownLine, saved = portfolio.addOne(like: line, card)
        keepShown(changed: nil, saved: saved, shown: shown)
        return added(saved)
    }

    /// Only for a line of several: the last copy is asked about first, and goes by `remove`.
    @discardableResult
    func removeOne(from line: CopyLine) -> Bool {
        // As it is by now: the second of two quick taps can still be about the line before the first one.
        let line = lines.first { $0.id == line.id } ?? line
        guard !paused, line.count > 1 else { return false }
        let shown = shownLine, result = portfolio.change(line, .one, .remove)
        // The copy is gone, so the line is kept, not the copy.
        keepShown(changed: nil, saved: result == .done, shown: shown)
        return came(of: result)
    }

    // From a menu. It is drawn anew while it is open, so another choice may have come under the finger too: that is said.

    @discardableResult
    func change(_ line: CopyLine, _ which: Portfolio.Which, _ change: CopyChange) -> Bool {
        let shown = shownLine
        return chosen {
            let result = portfolio.change(line, which, change)
            keepShown(changed: which == .one ? line : nil, saved: result == .done, shown: shown)
            return result
        }
    }

    /// All copies of these lines. A condition is only for those that aren't graded.
    @discardableResult
    func change(_ lines: [CopyLine], _ change: CopyChange) -> Bool {
        var lines = lines
        if case .condition = change { lines.removeAll { $0.grading != nil } }
        let shown = shownLine
        return chosen {
            let result = portfolio.change(lines, change)
            keepShown(changed: nil, saved: result == .done, shown: shown)
            return result
        }
    }

    /// The one of the line's copies that `grade` is about.
    func copy(of line: CopyLine) -> PortfolioCopy { line.copies[0] }

    /// Grades one copy, or with nil takes its grading away. After a sheet, so it doesn't wait, and `line` is as it was when the sheet was
    /// opened: a copy that isn't like that any more is left alone.
    @discardableResult
    func grade(_ line: CopyLine, _ grading: Grading?) -> Bool {
        let shown = shownLine, result = portfolio.change(line, .one, .grading(grading))
        keepShown(changed: line, saved: result == .done, shown: shown)
        return came(of: result)
    }

    private func chosen(_ change: () -> Portfolio.CopyResult) -> Bool {
        if paused {
            changedElsewhere = true
            return false
        }
        return came(of: change())
    }

    /// After a question, which is about the lines it was asked with, so it doesn't wait.
    @discardableResult
    func remove(_ lines: [CopyLine]) -> Bool {
        let shown = shownLine, result = portfolio.change(lines, .remove)
        keepShown(changed: nil, saved: result == .done, shown: shown)
        return came(of: result)
    }

    @discardableResult
    func add(version: String) -> Bool { added(portfolio.add(card, version: version)) }

    private func added(_ saved: Bool) -> Bool {
        if saved { (changedElsewhere, mine) = (false, lines) }
        return saved
    }

    private func came(of result: Portfolio.CopyResult) -> Bool {
        if result != .failed { changedElsewhere = result == .changed }
        if result == .done { mine = lines }
        return result == .done
    }
}
