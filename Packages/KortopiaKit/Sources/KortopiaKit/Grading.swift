import Foundation

/// That a company has judged a copy, given it a grade and sealed it in a plastic case. One thing: a change says all of it again.
public struct Grading: Codable, Hashable, Sendable {
    /// The server's codes. They can be ones that this version, or the list on the phone, doesn't know: they are shown as they are, and kept.
    public let company, grade: String
    /// The number on the label, as text: it can begin with zeros. Nil when the user hasn't added it.
    ///
    /// It says which slab somebody owns, so it is never logged, never in an error text, and only sent to the user's own server.
    public let number: String?

    public init(company: String, grade: String, number: String? = nil) {
        (self.company, self.grade) = (company, grade)
        self.number = number.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The same grade from the same company, whichever slab it is.
    public var withoutNumber: Grading { Grading(company: company, grade: grade) }
}

/// Without the number, also where something that has a grading in it is printed.
extension Grading: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "\(company) \(grade)\(number == nil ? "" : " (with a number)")" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["company": company, "grade": grade]) }
}

/// A company that grades cards, as the server describes it. The names are what is printed on the label, and are never translated.
public struct GradingCompany: Codable, Hashable, Sendable, Identifiable {
    public struct Grade: Codable, Hashable, Sendable, Identifiable {
        /// Not a number: "pristine-10" and "authentic" are codes too. Only means something together with the company.
        public let code, name: String
        /// The company's own words for it, such as "Gem Mint". Not every grade has them.
        public let title: String?
        public var id: String { code }

        public init(code: String, name: String, title: String? = nil) { (self.code, self.name, self.title) = (code, name, title) }
    }

    public let code, name: String
    /// What the whole number has to match.
    public let numberPattern: String
    /// An invented one, to show what they look like. If it has only digits, so do all numbers of the company.
    public let numberExample: String
    /// Where a number can be looked up, with "{number}" in its place. Nil: nowhere that we know of.
    public let page: String?
    /// The best first.
    public let grades: [Grade]
    public var id: String { code }

    public init(code: String, name: String, numberPattern: String, numberExample: String, page: String? = nil, grades: [Grade]) {
        (self.code, self.name, self.numberPattern, self.numberExample) = (code, name, numberPattern, numberExample)
        (self.page, self.grades) = (page, grades)
    }

    public func grade(_ code: String) -> Grade? { grades.first { $0.code == code } }
}
