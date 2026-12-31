import Foundation
import KortopiaKit

/// What the label of a slab says. Decided here; the view only draws it.
struct SlabLabel: Equatable {
    /// The company's code when its own design applies, nil for the neutral case.
    var design: String?
    /// Names from the server's list, or the codes as they are when the list doesn't know them.
    var company, grade: String
    /// The company's own words for the grade, such as "Gem Mint". Nil when it has none.
    var gradeTitle: String?
    var name, set: String
    /// The set's release year, nil when the set has none or isn't known.
    var year: String?
    /// The card number as printed, such as "095/098".
    var number: String
    /// The number on the label. Nil when the user hasn't added it.
    var cert: String?
    /// The company's page for the number, nil when there is none.
    var page: URL?

    /// - Parameter releaseDate: the set's, such as "2023-03-31", for the year on the label.
    /// - Parameter designs: the company codes that have a design of their own.
    static func label(card: SavedCard, releaseDate: String?, grading: Grading, list: GradingList, designs: Set<String>) -> SlabLabel {
        let company = list[grading.company], grade = company?.grade(grading.grade)
        return SlabLabel(design: grade != nil && designs.contains(grading.company) ? grading.company : nil,
                         company: company?.name ?? grading.company,
                         grade: grade?.name ?? grading.grade,
                         gradeTitle: grade?.title,
                         name: card.name, set: card.setName, year: year(from: releaseDate), number: card.number,
                         cert: grading.number, page: list.page(grading))
    }

    /// The year of a set's release date, such as "2023" out of "2023-03-31". Nil when there is none, or it isn't a year.
    static func year(from releaseDate: String?) -> String? {
        guard let year = releaseDate.map({ String($0.prefix(4)) }), year.count == 4, year.allSatisfy(\.isNumber) else { return nil }
        return year
    }
}

/// Without the number on the label: it is never logged or printed. The page has it in its address, so it is left out too.
extension SlabLabel: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "\(company) \(grade)\(cert == nil ? "" : " (with a number)")" }
    var debugDescription: String { description }
    var customMirror: Mirror {
        var children: [(label: String?, value: Any)] = [
            ("company", company), ("grade", grade), ("name", name), ("set", set), ("number", number)
        ]
        if let design { children.append(("design", design)) }
        if let gradeTitle { children.append(("gradeTitle", gradeTitle)) }
        if let year { children.append(("year", year)) }
        return Mirror(self, children: children)
    }
}
