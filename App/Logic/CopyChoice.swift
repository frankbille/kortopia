import Foundation
import KortopiaKit

/// Which line's picture the card's page shows. Decided here, with tests; the view only draws it.
struct CopyChoice: Equatable {
    /// The copies of the chosen line, oldest first, and the version that line was in. Nil: no chip was tapped and
    /// no change has kept the shown line.
    private(set) var chosen: (ids: [String], version: String)?
    /// The version the page was opened from, whose lines come first.
    let opened: String?

    init(opened: String?) { self.opened = opened }

    /// Shows the line of a chip. All of the line's copies are kept, oldest first, so that the choice follows the
    /// line while any of them is in it, also when another device has taken its oldest copy away.
    mutating func choose(_ line: CopyLine) { chosen = (line.copies.reversed().map(\.id), line.version) }

    /// Keeps the picture on one copy that a change was made to, by its id and the version its line was in.
    mutating func choose(copyID: String, version: String) { chosen = ([copyID], version) }

    /// The line to show, in order:
    /// 1. the line that contains a chosen copy, the oldest first (also when its line has merged into another, e.g.
    ///    when its grading was taken away);
    /// 2. the first line of the chosen copies' version;
    /// 3. the first line of the opened version;
    /// 4. the first graded line;
    /// 5. the first line. Nil when there are no lines.
    func line(in lines: [CopyLine]) -> CopyLine? {
        if let chosen {
            for id in chosen.ids {
                if let line = lines.first(where: { $0.copies.contains { $0.id == id } }) { return line }
            }
            if let line = lines.first(where: { $0.version == chosen.version }) { return line }
        }
        if let opened, let line = lines.first(where: { $0.version == opened }) { return line }
        return lines.first { $0.grading != nil } ?? lines.first
    }

    /// Whether a chip per line is shown under the picture: several lines, and one of them graded.
    func showsChips(in lines: [CopyLine]) -> Bool { lines.count > 1 && lines.contains { $0.grading != nil } }

    /// A tuple is not Equatable, so the parts are compared.
    static func == (lhs: CopyChoice, rhs: CopyChoice) -> Bool {
        lhs.opened == rhs.opened && lhs.chosen?.ids == rhs.chosen?.ids && lhs.chosen?.version == rhs.chosen?.version
    }
}
