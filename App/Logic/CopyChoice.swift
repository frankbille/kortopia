import Foundation
import KortopiaKit

/// Which line's picture the card's page shows. Decided here, with tests; the view only draws it.
struct CopyChoice: Equatable {
    /// The copy whose line was chosen on a chip, by its id, and the version that line was in. Nil: no chip was tapped.
    private(set) var chosen: (id: String, version: String)?
    /// The version the page was opened from, whose lines come first.
    let opened: String?

    init(opened: String?) { self.opened = opened }

    /// Shows the line of a chip. The line's id is its oldest copy, so the choice follows the line while that copy is in it.
    mutating func choose(_ line: CopyLine) { chosen = (line.id, line.version) }

    /// The line to show, in order:
    /// 1. the line that contains the chosen copy (also when its line has merged into another, e.g. when its grading was taken away);
    /// 2. the first line of the chosen copy's version;
    /// 3. the first line of the opened version;
    /// 4. the first graded line;
    /// 5. the first line. Nil when there are no lines.
    func line(in lines: [CopyLine]) -> CopyLine? {
        if let chosen {
            if let line = lines.first(where: { $0.copies.contains { $0.id == chosen.id } }) { return line }
            if let line = lines.first(where: { $0.version == chosen.version }) { return line }
        }
        if let opened, let line = lines.first(where: { $0.version == opened }) { return line }
        return lines.first { $0.grading != nil } ?? lines.first
    }

    /// Whether a chip per line is shown under the picture: several lines, and one of them graded.
    func showsChips(in lines: [CopyLine]) -> Bool { lines.count > 1 && lines.contains { $0.grading != nil } }

    /// A tuple is not Equatable, so the parts are compared.
    static func == (lhs: CopyChoice, rhs: CopyChoice) -> Bool {
        lhs.opened == rhs.opened && lhs.chosen?.id == rhs.chosen?.id && lhs.chosen?.version == rhs.chosen?.version
    }
}
