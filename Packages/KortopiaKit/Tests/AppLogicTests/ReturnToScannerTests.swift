import Foundation
import Testing
@testable import AppLogic

struct ReturnToScannerTests {
    let left = Date(timeIntervalSinceReferenceDate: 0)

    @Test(arguments: [(0.0, false), (299.0, false), (300.0, true), (86400.0, true)])
    func afterTimeInBackground(seconds: Double, returns: Bool) {
        var rule = ReturnToScanner()
        rule.enteredBackground(at: left)
        let result = rule.becameActive(at: left + seconds)
        #expect(result == returns)
    }

    @Test func activeWithoutHavingLeft() {
        var rule = ReturnToScanner()
        let result = rule.becameActive(at: left)
        #expect(!result)
    }

    @Test func countsEachTimeAwayOnce() {
        var rule = ReturnToScanner()
        rule.enteredBackground(at: left)
        let first = rule.becameActive(at: left + 600)
        let second = rule.becameActive(at: left + 1200)
        #expect(first && !second)
    }
}
