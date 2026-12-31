import Foundation
import Testing
@testable import KortopiaKit

/// A change to the portfolio is never lost, never doubled, and never ends at another user, whatever happens on the way.
@Suite struct PortfolioSyncTests {
    let server = PretendServer()

    private func agree(_ phones: Phone..., sourceLocation: SourceLocation = #_sourceLocation) throws {
        let there = server.copies("mira").mapValues(\.version)
        for phone in phones {
            #expect(try phone.copies == there, sourceLocation: sourceLocation)
            #expect(try phone.portfolio.unsent() == 0, sourceLocation: sourceLocation)
        }
    }

    @Test func whatIsDoneOfflineIsSentLater() async throws {
        let phone = try Phone(server)
        let ids = try phone.portfolio.add(card(), version: "normal", count: 3)
        try phone.portfolio.change([ids[0]], to: "reverse")
        try phone.portfolio.remove([ids[1]])
        #expect(try phone.portfolio.unsent() == 3)
        server.change { $0.trouble = [.noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await phone.engine.sync(.everything) }
        #expect(try phone.copies == [ids[0]: "reverse", ids[2]: "normal"])
        #expect(try phone.portfolio.unsent() == 3)
        try await phone.engine.sync(.everything)
        #expect(server.copies("mira").mapValues(\.version) == [ids[0]: "reverse", ids[2]: "normal"])
        try agree(phone)
    }

    @Test func aLostAnswerDoublesNothing() async throws {
        let phone = try Phone(server)
        try await phone.engine.sync(.portfolio)
        let ids = try phone.portfolio.add(card(), version: "normal", count: 2)
        server.change { $0.trouble = [.loseAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await phone.engine.sync(.portfolio) }
        #expect(server.copies("mira").count == 2)
        #expect(try phone.portfolio.unsent() == 2)
        // More is done before it is sent again.
        try phone.portfolio.remove([ids[0]])
        try phone.portfolio.add(card(), version: "normal")
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira").count == 2)
        try agree(phone)
    }

    @Test func aBrokenAnswerIsAskedForAgain() async throws {
        let phone = try Phone(server)
        try phone.portfolio.add(card(), version: "normal")
        server.change { $0.trouble = [.slow(.zero), .cutOff] }
        await #expect(throws: ServerError.unreadable) { try await phone.engine.sync(.portfolio) }
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira").count == 1)
        try agree(phone)
    }

    @Test func whatIsDoneDuringASyncStaysAndIsSentInTheSameRun() async throws {
        let phone = try Phone(server), portfolio = phone.portfolio
        try await phone.engine.sync(.portfolio)
        let ids = try portfolio.add(card(), version: "normal", count: 3)
        server.change { $0.trouble = [.meanwhile {
            try portfolio.change([ids[0]], to: "reverse")
            try portfolio.remove([ids[1]])
            try portfolio.add(card("sv01-002"), version: "normal")
        }] }
        try await phone.engine.sync(.portfolio)
        let copies = try phone.copies
        #expect(copies.count == 3 && copies[ids[0]] == "reverse" && copies[ids[1]] == nil && copies[ids[2]] == "normal")
        try agree(phone)
    }

    @Test func twoDevicesHaveWhatBothAdded() async throws {
        let phone = try Phone(server), tablet = try Phone(server)
        try phone.portfolio.add(card(), version: "normal", count: 2)
        try tablet.portfolio.add(card(), version: "normal")
        for device in [phone, tablet, phone] { try await device.engine.sync(.portfolio) }
        #expect(try phone.portfolio.entries().map(\.quantity) == [3])
        try agree(phone, tablet)
    }

    /// The server sends nothing for a change that ends as it began, so the phone has to work it out from what it was told before.
    @Test func aCopyRemovedElsewhereWhileItIsChangedHereIsGoneOnBoth() async throws {
        let phone = try Phone(server), portfolio = phone.portfolio
        let id = try portfolio.add(card(), version: "normal")[0]
        try await phone.engine.sync(.portfolio)
        server.edit("mira", { $0.removed = true }, copy: id)
        server.change { $0.trouble = [.meanwhile {
            try portfolio.change([id], to: "reverse")
            try portfolio.change([id], to: "normal")
        }] }
        try await phone.engine.sync(.portfolio)
        #expect(try phone.copies.isEmpty)
        try agree(phone)
    }

    @Test func theLastOneToArriveDecidesTheVersion() async throws {
        let phone = try Phone(server)
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        try await phone.engine.sync(.portfolio)
        server.edit("mira", { $0.version = "holo" }, copy: id)
        try phone.portfolio.change([id], to: "reverse")
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira")[id]?.version == "reverse")
        server.edit("mira", { $0.version = "holo" }, copy: id)
        try await phone.engine.sync(.portfolio)
        #expect(try phone.copies == [id: "holo"])
        try agree(phone)
    }

    @Test func aServerThatWasPutBackGetsWhatItLost() async throws {
        let phone = try Phone(server)
        let early = try phone.portfolio.add(card(), version: "normal")[0]
        try await phone.engine.sync(.portfolio)
        let backup = server.change { $0.users }
        let late = try phone.portfolio.add(card("sv01-002"), version: "reverse")[0]
        try await phone.engine.sync(.portfolio)
        server.change { $0.users = backup; $0.epoch += 1 }
        let unsent = try phone.portfolio.add(card("sv01-003"), version: "normal")[0]
        try phone.portfolio.change([late], to: "holo")
        try await phone.engine.sync(.portfolio)
        #expect(try phone.copies == [early: "normal", late: "holo", unsent: "normal"])
        #expect(server.copies("mira")[late]?.addedAt == server.copies("mira")[late]?.addedAt)
        try agree(phone)
    }

    @Test func startingOverDoesNotBringBackWhatWasRemovedElsewhere() async throws {
        let phone = try Phone(server)
        let ids = try phone.portfolio.add(card(), version: "normal", count: 2)
        // Saved there, but the phone never heard.
        try await phone.engine.sync(.portfolio)
        let lost = try phone.portfolio.add(card("sv01-002"), version: "normal")[0]
        server.change { $0.trouble = [.loseAnswer] }
        try? await phone.engine.sync(.portfolio)
        for id in [ids[0], lost] { server.edit("mira", { $0.removed = true }, copy: id) }
        server.change { $0.epoch += 1 }
        try await phone.engine.sync(.portfolio)
        #expect(try phone.copies == [ids[1]: "normal"])
        try agree(phone)
    }

    @Test func startingOverCanBeCutOff() async throws {
        let phone = try Phone(server)
        for _ in 0..<10 { _ = server.add("mira", card()) }
        let mine = try phone.portfolio.add(card("sv01-002"), version: "normal")[0]
        try await phone.engine.sync(.portfolio)
        server.change { $0.epoch += 1; $0.pageSize = 3; $0.users["mira"]!.copies[mine] = nil }
        let requests = server.paths.count
        server.change { $0.trouble = [.slow(.zero), .slow(.zero), .slow(.zero), .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await phone.engine.sync(.portfolio) }
        #expect(try phone.copies.count == 11) // all are still shown
        let late = try phone.portfolio.add(card("sv01-003"), version: "normal")[0]
        try await phone.engine.sync(.portfolio)
        #expect(server.paths.count - requests < 10) // it went on from where it was
        #expect(server.copies("mira").count == 12 && server.copies("mira")[late] != nil && server.copies("mira")[mine] != nil)
        try agree(phone)
    }

    @Test func aRefusedCardIsKeptAndCountedAsUnsent() async throws {
        let phone = try Phone(server)
        server.change { $0.refusedVersions = ["odd"] }
        let id = try phone.portfolio.add(card(), version: "odd")[0]
        try phone.portfolio.add(card(), version: "normal")
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira").count == 1)
        #expect(try phone.copies[id] == "odd")
        #expect(try phone.portfolio.unsent() == 1)
        // Once it can be accepted, it comes along.
        server.change { $0.refusedVersions = [] }
        try phone.portfolio.change([id], to: "normal")
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira").count == 2)
        try agree(phone)
    }

    @Test func aRefusedChangeEndsAsTheServerHasIt() async throws {
        let phone = try Phone(server)
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        try await phone.engine.sync(.portfolio)
        server.change { $0.refusedVersions = ["odd"] }
        try phone.portfolio.change([id], to: "odd")
        try await phone.engine.sync(.portfolio)
        #expect(try phone.copies == [id: "normal"])
        try agree(phone)
    }

    @Test func manyChangesAreSentInParts() async throws {
        let phone = try Phone(server)
        try phone.portfolio.add(card(), version: "normal", count: 2500)
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira").count == 2500)
        let sizes = server.change { $0.requests }.map { ((try! JSONSerialization.jsonObject(with: $0.body!) as! [String: Any])["changes"] as! [Any]).count }
        #expect(sizes.max() == 1000)
        try agree(phone)
    }

    @Test func aServerThatNeverGetsFurtherIsNotAskedForEver() async throws {
        let phone = try Phone(server)
        server.change { $0.epoch = 1; $0.trouble = [.status(410, "cursor_expired")] }
        await #expect(throws: ServerError.startOver) { try await phone.engine.sync(.portfolio) }
        #expect(server.paths.count == 1)
    }

    /// The server skips a change it has seen, without saying that the copy of that "add" is removed. The same in the server's `Portfolio.kt`.
    @Test func aRemovedCopyThatIsAddedAgainGoesAlsoWhenTheAnswerIsLost() async throws {
        let phone = try Phone(server)
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        try await phone.engine.sync(.portfolio)
        server.edit("mira", { $0.removed = true }, copy: id)
        server.change { $0.epoch += 1; $0.trouble = [.slow(.zero), .slow(.zero), .loseAnswer] } // 410, everything, the "add"
        await #expect(throws: ServerError.noAnswer) { try await phone.engine.sync(.portfolio) }
        try await phone.engine.sync(.portfolio)
        try agree(phone)
    }

    /// The server saves each request by itself, so what was done in one go isn't split over two.
    @Test func whatWasDoneInOneGoIsSentInOneRequest() async throws {
        let phone = try Phone(server)
        let ids = try phone.portfolio.add(card(), version: "normal", count: 40)
        try await phone.engine.sync(.portfolio)
        let before = server.change { $0.requests.count }
        for index in 0..<990 { try phone.portfolio.add(card("sv01-002"), version: "normal", at: Date(timeIntervalSince1970: Double(index))) }
        try phone.portfolio.change(ids.map { shown($0) }, .version("reverse"), at: Date(timeIntervalSince1970: 5000))
        try await phone.engine.sync(.portfolio)
        #expect(sizes(after: before).filter { $0 > 0 } == [990, 40])
        try agree(phone)
    }

    @Test func moreInOneGoThanARequestTakesIsStillSent() async throws {
        let phone = try Phone(server)
        try await phone.engine.sync(.portfolio)
        let before = server.change { $0.requests.count }
        try phone.portfolio.add(card(), version: "normal", count: 10, at: Date(timeIntervalSince1970: 1))
        try phone.portfolio.add(card("sv01-002"), version: "normal", count: 1500, at: Date(timeIntervalSince1970: 2))
        try await phone.engine.sync(.portfolio)
        #expect(sizes(after: before).filter { $0 > 0 } == [10, 1000, 500])
        try agree(phone)
    }

    // MARK: Copies as they were shown, on two devices

    /// Two devices that both have these copies.
    private func two(_ count: Int = 2) async throws -> (phone: Phone, tablet: Phone, ids: [String]) {
        let phone = try Phone(server), tablet = try Phone(server)
        let ids = try phone.portfolio.add(card(), version: "normal", count: count)
        for device in [phone, tablet] { try await device.engine.sync(.portfolio) }
        return (phone, tablet, ids)
    }

    private func sync(_ devices: Phone...) async throws {
        for device in devices + devices { try await device.engine.sync(.portfolio) }
    }

    @Test func changingAllOfflineReachesTheServer() async throws {
        let phone = try Phone(server)
        let ids = try phone.portfolio.add(card(), version: "normal", count: 40)
        try await phone.engine.sync(.portfolio)
        server.change { $0.trouble = [.noAnswer] }
        try phone.portfolio.change(ids.map { shown($0) }, .condition("played"))
        await #expect(throws: ServerError.noAnswer) { try await phone.engine.sync(.portfolio) }
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira").values.map(\.condition) == Array(repeating: "played", count: 40))
        try agree(phone)
    }

    @Test func aVersionHereAndAConditionThereOfOneCopyAreBothKept() async throws {
        let (phone, tablet, ids) = try await two()
        try phone.portfolio.change([shown(ids[0])], .version("reverse"))
        try tablet.portfolio.change([shown(ids[0])], .condition("good"))
        try await sync(phone, tablet)
        #expect(server.copies("mira")[ids[0]]?.version == "reverse" && server.copies("mira")[ids[0]]?.condition == "good")
        try agree(phone, tablet)
        try agreeOnConditions(phone, tablet)
    }

    @Test func changesOfTwoCopiesThatWereAlikeAreNeverMixed() async throws {
        let (phone, tablet, ids) = try await two()
        try phone.portfolio.change([shown(ids[0])], .version("reverse"))
        try tablet.portfolio.change([shown(ids[1])], .condition("poor"))
        try await sync(phone, tablet)
        let there = server.copies("mira")
        #expect(there[ids[0]]?.version == "reverse" && there[ids[0]]?.condition == "")
        #expect(there[ids[1]]?.version == "normal" && there[ids[1]]?.condition == "poor")
        try agree(phone, tablet)
        try agreeOnConditions(phone, tablet)
    }

    @Test func aCopyRemovedHereAndChangedOfflineThereIsGoneOnBoth() async throws {
        let (phone, tablet, ids) = try await two(1)
        try phone.portfolio.change([shown(ids[0])], .remove)
        try tablet.portfolio.change([shown(ids[0])], .version("reverse"))
        try await sync(phone, tablet)
        #expect(try phone.copies.isEmpty)
        try agree(phone, tablet)
    }

    @Test func changingAllWhileOneIsRemovedElsewhereChangesTheRest() async throws {
        let (phone, tablet, ids) = try await two(3)
        try tablet.portfolio.change([shown(ids[1])], .remove)
        try await tablet.engine.sync(.portfolio)
        try phone.portfolio.change(ids.map { shown($0) }, .version("reverse"))
        try await sync(phone, tablet)
        #expect(server.copies("mira").mapValues(\.version) == [ids[0]: "reverse", ids[2]: "reverse"])
        try agree(phone, tablet)
    }

    private func shown(_ id: String) -> ShownCopy { ShownCopy(id: id, cardID: "en/sv01-001", version: "normal", condition: "", grading: nil) }

    private func sizes(after: Int) -> [Int] {
        server.change { Array($0.requests.dropFirst(after)) }.filter { $0.path == "/portfolio/sync" }.map {
            ((try! JSONSerialization.jsonObject(with: $0.body!) as! [String: Any])["changes"] as! [Any]).count
        }
    }

    // MARK: Conditions

    private func conditions(_ phone: Phone) throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try phone.portfolio.entries().flatMap(\.copies).map { ($0.id, $0.condition) })
    }

    private func agreeOnConditions(_ phones: Phone..., sourceLocation: SourceLocation = #_sourceLocation) throws {
        let there = server.copies("mira").mapValues(\.condition)
        for phone in phones { #expect(try conditions(phone) == there, sourceLocation: sourceLocation) }
    }

    /// The changes of the latest request, as they were sent.
    private func sent() -> [[String: Any]] {
        let body = server.change { $0.requests.last { $0.path == "/portfolio/sync" }!.body! }
        return (try! JSONSerialization.jsonObject(with: body) as! [String: Any])["changes"] as! [[String: Any]]
    }

    @Test(arguments: [false, true]) func aConditionSetOfflineArrivesLater(answerLost: Bool) async throws {
        let phone = try Phone(server)
        let ids = try phone.portfolio.add(card(), version: "normal", count: 2)
        try await phone.engine.sync(.portfolio)
        try phone.portfolio.change([ids[0]], condition: "near-mint")
        server.change { $0.trouble = [answerLost ? .loseAnswer : .noAnswer] }
        await #expect(throws: ServerError.noAnswer) { try await phone.engine.sync(.portfolio) }
        #expect(try phone.portfolio.unsent() == 1)
        try await phone.engine.sync(.portfolio)
        #expect(sent().allSatisfy { $0["version"] == nil && $0["condition"] as? String == "near-mint" })
        #expect(server.copies("mira")[ids[0]]?.condition == "near-mint" && server.copies("mira")[ids[1]]?.condition == "")
        try agreeOnConditions(phone)
        try phone.portfolio.change([ids[0]], condition: "")
        try await phone.engine.sync(.portfolio)
        #expect(sent().map { $0["condition"] as? String } == [""])
        #expect(server.copies("mira")[ids[0]]?.condition == "")
        try agreeOnConditions(phone)
        try agree(phone)
    }

    @Test func aConditionHereAndAVersionThereBothSurvive() async throws {
        let phone = try Phone(server), tablet = try Phone(server)
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        for device in [phone, tablet] { try await device.engine.sync(.portfolio) }
        try tablet.portfolio.change([id], to: "reverse")
        try phone.portfolio.change([id], condition: "good")
        for device in [tablet, phone, tablet] { try await device.engine.sync(.portfolio) }
        #expect(server.copies("mira")[id]?.version == "reverse" && server.copies("mira")[id]?.condition == "good")
        try agreeOnConditions(phone, tablet)
        try agree(phone, tablet)
    }

    @Test func theLastConditionToArriveCounts() async throws {
        let phone = try Phone(server), tablet = try Phone(server)
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        for device in [phone, tablet] { try await device.engine.sync(.portfolio) }
        try phone.portfolio.change([id], condition: "mint")
        try tablet.portfolio.change([id], condition: "played")
        for device in [phone, tablet, phone] { try await device.engine.sync(.portfolio) }
        #expect(server.copies("mira")[id]?.condition == "played")
        try agreeOnConditions(phone, tablet)
    }

    @Test func aCopyRemovedElsewhereWhileItsConditionWasChangedIsGoneOnBoth() async throws {
        let phone = try Phone(server), tablet = try Phone(server)
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        for device in [phone, tablet] { try await device.engine.sync(.portfolio) }
        try tablet.portfolio.remove([id])
        try phone.portfolio.change([id], condition: "good")
        for device in [tablet, phone, tablet] { try await device.engine.sync(.portfolio) }
        #expect(try phone.copies.isEmpty)
        try agree(phone, tablet)
    }

    @Test func aConditionThatThisVersionDoesNotKnowIsKept() async throws {
        let phone = try Phone(server), portfolio = phone.portfolio
        let id = try portfolio.add(card(), version: "normal")[0]
        try await phone.engine.sync(.portfolio)
        server.edit("mira", { $0.condition = "psa-10" }, copy: id)
        try await phone.engine.sync(.portfolio)
        let before = server.change { $0.requests.count }
        try portfolio.change([id], to: "reverse")
        try await phone.engine.sync(.portfolio)
        try portfolio.add(card(), version: "reverse")
        try await phone.engine.sync(.portfolio)
        try portfolio.remove([try portfolio.entries()[0].copies[0].id])
        try await phone.engine.sync(.portfolio)
        server.change { $0.epoch += 1 }
        try await phone.engine.sync(.portfolio)
        #expect(try conditions(phone) == [id: "psa-10"])
        for request in server.change({ Array($0.requests.dropFirst(before)) }) {
            let changes = (try JSONSerialization.jsonObject(with: request.body!) as! [String: Any])["changes"] as! [[String: Any]]
            #expect(changes.allSatisfy { $0["condition"] == nil })
        }
        try agreeOnConditions(phone)
        try agree(phone)
    }

    @Test func aServerThatWasPutBackGetsTheConditionAgain() async throws {
        let phone = try Phone(server)
        try await phone.engine.sync(.portfolio)
        let backup = server.change { $0.users }
        let id = try phone.portfolio.add(card(), version: "normal")[0]
        try phone.portfolio.change([id], condition: "excellent")
        try await phone.engine.sync(.portfolio)
        server.change { $0.users = backup; $0.epoch += 1 }
        try await phone.engine.sync(.portfolio)
        #expect(server.copies("mira")[id]?.condition == "excellent")
        try agreeOnConditions(phone)
        try agree(phone)
    }

    private func agreeOnGradings(_ phones: Phone..., sourceLocation: SourceLocation = #_sourceLocation) throws {
        let there = server.gradings()
        for phone in phones {
            let copies = try phone.portfolio.entries().flatMap(\.copies)
            let here = Dictionary(uniqueKeysWithValues: copies.compactMap { copy in copy.grading.map { (copy.id, $0) } })
            #expect(here == there, sourceLocation: sourceLocation)
        }
    }

    /// Two devices, and everything that can go wrong, in an order nobody thought of.
    @Test(arguments: 0..<300) func anythingInAnyOrder(seed: Int) async throws {
        let story = Story(seed: seed)
        // It takes gradings, or not yet.
        if story.roll(0...3) > 0 { server.takeGradings() }
        let devices = [try Phone(server), try Phone(server)]
        server.change { $0.pageSize = story.roll(1...5) }
        var backup: [String: PretendServer.User]?, putBack = false
        for _ in 0..<40 {
            let device = devices[story.roll(0...1)]
            switch story.roll(0...13) {
            case 0...5: try story.act(on: device)
            case 12: server.change { $0.gradingCompanies = nil }
            case 13: server.takeGradings()
            case 6: server.change { $0.epoch += 1 }
            case 7: backup = server.change { $0.users }
            case 8 where backup != nil:
                // Put back to an earlier time.
                server.change { $0.users = backup!; $0.epoch += 1 }
                putBack = true
            default:
                server.change { state in
                    state.trouble = (0..<story.roll(0...4)).map { _ in
                        switch story.roll(0...4) {
                        case 0: .loseAnswer
                        case 1: .cutOff
                        case 2: .noAnswer
                        case 3: .slow(.zero)
                        default: .meanwhile { try story.act(on: device) }
                        }
                    }
                }
                try? await device.engine.sync(.portfolio)
            }
        }
        server.takeGradings()
        server.change { $0.trouble = [] }
        for device in devices + devices { try await device.engine.sync(.portfolio) }
        try agree(devices[0], devices[1])
        try agreeOnGradings(devices[0], devices[1])
        try agreeOnConditions(devices[0], devices[1])
        let there = Set(server.copies("mira").keys)
        #expect(story.added.subtracting(story.removed).subtracting(there).isEmpty, "lost")
        #expect(there.subtracting(story.added).isEmpty, "from nowhere")
        // A server that was put back may have what was removed since: it is believed.
        if !putBack { #expect(there.isDisjoint(with: story.removed), "came back") }
    }
}

/// What somebody does with their cards, by chance but the same each time. Never used by two at once.
private final class Story: @unchecked Sendable {
    private var dice: Dice
    private(set) var added = Set<String>(), removed = Set<String>()

    init(seed: Int) { dice = Dice(state: UInt64(seed + 1)) }

    func roll(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &dice) }

    func act(on phone: Phone) throws {
        let here = try phone.copies.keys.sorted().shuffled(using: &dice), version = ["normal", "reverse", "holo"][roll(0...2)]
        let gradings = [nil, Grading(company: "moss", grade: "9", number: "00000123"), Grading(company: "moss", grade: "10"),
                        Grading(company: "cove", grade: "9", number: "ABC00042")]
        switch roll(0...6) {
        case 5, 6: try phone.portfolio.change(Array(here.prefix(3)), grading: gradings[roll(0...3)])
        case 0, 1: added.formUnion(try phone.portfolio.add(card("sv01-00\(roll(1...3))"), version: version, count: roll(1...3)))
        case 2:
            removed.formUnion(here.prefix(2))
            try phone.portfolio.remove(Array(here.prefix(2)))
        case 3: try phone.portfolio.change(Array(here.prefix(3)), condition: ["", "near-mint", "psa-10"][roll(0...2)])
        default: try phone.portfolio.change(Array(here.prefix(3)), to: version)
        }
    }
}

private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
