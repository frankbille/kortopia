import Accelerate
import Foundation
import Testing
@testable import CardScanner

private let directory = URL(fileURLWithPath: #filePath)
    .appendingPathComponent("../../../../../CardData").standardized

struct CardDataTests {
    let sets: [CardSet], index: CardIndex

    init() throws {
        sets = try CardIndex.sets(in: directory)
        index = try CardIndex(directory: directory)
    }

    @Test func idsAreUniqueAndWellFormed() {
        let ids = index.cards.map(\.id)
        #expect(Set(ids).count == ids.count)
        let bad = ids.filter { $0.wholeMatch(of: #/[a-z]{2}(-[A-Za-z]{2,4})?/[A-Za-z0-9._\-!%?]+/#) == nil }
        #expect(bad == [])
    }

    @Test func rowsMatch() {
        #expect(index.cards.count == sets.reduce(0) { $0 + $1.cards.count })
        #expect(index.values.count == sets.reduce(0) { $0 + $1.rows } * index.dim * 2)
        #expect(index.dim == fingerprintLength)
    }

    @Test func everyCardCanBeRecognised() {
        #expect(index.cards.filter { $0.refs.isEmpty && $0.printed.flatMap { index.numberOnly[$0] } != $0 }.map(\.id) == [])
    }

    @Test func printsAreNormalised() {
        let values = index.values  // converted anew each time it is asked for
        let bad = stride(from: 0, to: values.count, by: index.dim).filter { start in
            let norm = sqrt(vDSP.sumOfSquares(values[start..<start + index.dim]))
            return !(abs(norm - 1) < 0.005)  // also true for NaN
        }
        #expect(bad == [])
    }
}
