import Foundation
import KortopiaKit

/// What VoiceOver reads for the chips under the picture. Decided here, with tests; the view only draws it.
enum ChipText {
    /// What VoiceOver says for a chip. The version's name when the lines span several versions; for a graded line the
    /// grading's name and then its number, or its place among the lines when it has no number; for an ungraded line its
    /// condition. Two chips never sound the same.
    static func label(for line: CopyLine, in lines: [CopyLine], names: [String: String], gradings: GradingList) -> String {
        var parts: [String] = []
        if Set(lines.map(\.version)).count > 1 {
            let name = names[line.version] ?? line.version
            if !name.isEmpty { parts.append(name) }
        }
        if let grading = line.grading {
            parts.append(gradings.name(grading))
            if let number = grading.number {
                parts.append(number)
            } else if lines.count > 1 {
                // The chip is one of the lines, so it is found. As strings, not Ints: an Int interpolation makes the
                // key "%lld of %lld", which the catalog does not have; "%@ of %@" is there, with its Danish.
                let index = lines.firstIndex(of: line)!
                let (place, total) = (String(index + 1), String(lines.count))
                parts.append(String(localized: "\(place) of \(total)"))
            }
        } else {
            parts.append(line.conditionText)
        }
        return parts.joined(separator: ", ")
    }
}
