import Foundation
import Testing
@testable import KortopiaKit

/// Days as the server counts them.
@Suite struct DayTests {
    private func day(_ text: String) -> Day { Day(text)! }
    private func at(_ moment: String) throws -> Day { Day(try Date(moment, strategy: .iso8601)) }

    @Test func textGoesBothWays() {
        #expect(day("1970-01-01").number == 0 && day("1970-01-02").number == 1)
        #expect(day("2030-06-15").text == "2030-06-15")
        #expect(day("2028-02-29").text == "2028-02-29")
        #expect(day("1969-12-31").number == -1 && day("1900-03-01").text == "1900-03-01")
        #expect(day("2030-06-14") < day("2030-06-15"))
    }

    @Test(arguments: ["", "June", "2030-06", "15-06-2030", "2030-13-01", "2030-02-30", "2030-06-15T10:00:00Z"]) func whatIsNoDayIsNone(text: String) {
        #expect(Day(text) == nil)
    }

    /// From midnight to midnight in Central Europe.
    @Test(arguments: [("2030-01-15T22:59:59Z", "2030-01-15"), ("2030-01-15T23:00:00Z", "2030-01-16"),
                      ("2030-07-15T21:59:59Z", "2030-07-15"), ("2030-07-15T22:00:00Z", "2030-07-16"),
                      // The clock goes an hour forward, and back.
                      ("2030-03-30T22:59:59Z", "2030-03-30"), ("2030-03-30T23:00:00Z", "2030-03-31"), ("2030-03-31T22:00:00Z", "2030-04-01"),
                      ("2030-10-26T22:00:00Z", "2030-10-27"), ("2030-10-27T22:59:59Z", "2030-10-27"), ("2030-10-27T23:00:00Z", "2030-10-28"),
                      ("1969-12-31T22:59:59Z", "1969-12-31"), ("1969-12-31T23:00:00Z", "1970-01-01")])
    func theDayOfAMoment(moment: String, text: String) throws {
        #expect(try at(moment).text == text)
    }

    @Test func earlierDays() {
        #expect(day("2030-03-31").before(.month) == day("2030-02-28"))
        #expect(day("2028-02-29").before(.year) == day("2027-02-28"))
        #expect(day("2030-06-15").before(.month, 3) == day("2030-03-15"))
        #expect(day("2030-04-03").before(.day, 7) == day("2030-03-27"))
        #expect(day("2030-04-03").before(.weekOfYear) == day("2030-03-27"))
    }
}
