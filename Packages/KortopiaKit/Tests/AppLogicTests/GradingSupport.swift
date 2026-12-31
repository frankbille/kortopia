import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import KortopiaKit
@testable import AppLogic

/// The companies as the server has them. All numbers in the tests are made up.
let gradingList = GradingList(companies: SampleData.gradingCompanies)

func psa(_ grade: String = "9", _ number: String? = nil) -> Grading { Grading(company: "psa", grade: grade, number: number) }
func cgc(_ grade: String = "pristine-10", _ number: String? = nil) -> Grading { Grading(company: "cgc", grade: grade, number: number) }

/// A database that has heard of the companies.
func gradingDatabase() throws -> PortfolioDatabase {
    let database = try PortfolioDatabase.inMemory()
    try database.store(SampleData.gradingCompanies)
    return database
}

/// The copy's id, newest of its card.
@discardableResult
func addCopy(_ database: PortfolioDatabase, _ card: Card, _ version: String = "normal", _ condition: String = "",
             _ grading: Grading? = nil) throws -> String {
    try database.add(SavedCard(card), version: version, condition: condition, grading: grading)[0]
}

extension Portfolio {
    func copy(_ id: String) -> PortfolioCopy? { entries.flatMap(\.copies).first { $0.id == id } }
}
