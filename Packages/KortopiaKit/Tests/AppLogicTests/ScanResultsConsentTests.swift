import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic
@testable import KortopiaKit

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee"), heracross = card("sv01-002", name: "Heracross", versions: ["holo"])

/// Everything that could make something be sent.
private func stir(_ phone: Collector) async {
    phone.results.opened()
    await phone.results.send()
    await phone.results.refresh()
    await phone.results.replay(with: ScanLog.data(3), while: { true }) { _ in Issue.record("a picture was looked at"); return nil }
}

/// Nothing without a yes, and nothing that was scanned without one.
@Suite(.serialized) struct ScanResultsConsentTests {
    private let phone = Collector()
    private var server: ScanServer { phone.server }
    private var results: ScanResults { phone.results }

    @Test(arguments: [Bool?.none, false])
    func nothingIsSentWithoutAYes(answer: Bool?) async throws {
        if let answer { results.say(answer) }
        phone.confirmedScan()
        await stir(phone)
        try await settle()
        phone.confirmedScan(eevee)
        await stir(phone)
        try await settle()
        #expect(server.private_.isEmpty)
        #expect(results.pile == nil && phone.log.pile == nil && !results.isOn)
    }

    @Test func nothingIsSentAfterItIsTurnedOff() async throws {
        try await phone.join()
        phone.confirmedScan()
        results.say(false)
        try await settle()
        let before = server.private_.count
        phone.confirmedScan(eevee)
        await stir(phone)
        try await settle()
        #expect(server.private_.count == before && server.posts.isEmpty && phone.log.pile == nil)
    }

    @Test func turnedOffWhileARequestIsOnItsWayTheAnswerChangesNothing() async throws {
        try await phone.join()
        phone.confirmedScan()
        server.hold("POST /me/scans")
        let sending = Task { await results.send() }
        try await eventually { server.change { $0.waiting } == 1 }
        results.say(false)
        let off = results.state
        server.release()
        await sending.value
        try await settle()
        #expect(results.state == off && results.state.count == 0)
        await results.send()
        #expect(server.posts.count == 1)
    }

    @Test func turnedOffBetweenTwoBatchesNothingMoreIsSent() async throws {
        try await phone.join()
        for _ in 0..<60 { phone.confirmedScan() }
        server.hold("POST /me/scans")
        let sending = Task { await results.send() }
        try await eventually { server.change { $0.waiting } == 1 }
        results.say(false)
        server.release()
        await sending.value
        try await settle()
        #expect(server.sentBatches.map(\.count) == [50])
    }

    @Test func aScanFromBeforeTheYesOrWhileOffIsNeverSent() async throws {
        let before = phone.scan()
        try await phone.join()
        let during = phone.scan()
        results.say(false)
        let off = phone.scan(eevee)
        phone.log.confirmed(pineco.id, stamp: before)
        phone.log.corrected(heracross, stamp: off)
        phone.log.corrected(heracross, stamp: during)
        try await settle()
        #expect(server.posts.isEmpty)

        results.say(true)
        try await settle()
        phone.log.wrong(pineco, stamp: before)
        phone.log.confirmed(eevee.id, stamp: off)
        await results.send()
        // Only the one that was scanned while it was on, with what was said about it while it was off.
        #expect(server.sentScans.count == 1)
        let sent = try #require(server.sentScans.first)
        #expect(sent["id"] as? String == phone.id(during))
        #expect(sent["truth"] as? String == "corrected" && sent["rightCard"] as? String == heracross.id && sent["revision"] as? Int == 2)
        phone.restart()
        await phone.results.send()
        #expect(server.posts.count == 1 && server.faults.isEmpty)
    }

    @Test func aScanWithoutAPileIsNeverSent() async throws {
        // As the log of an app from before, and of a time when nobody had said yes.
        phone.confirmedScan()
        let other = ScanLog(directory: phone.scans, source: phone.source)
        other.pile = UUID().uuidString
        other.scan(pineco, how: .number, ms: 1, frames: 1, result: FrameResult(), cards: 3, stamp: phone.stamp(), frame: Collector.frame)
        other.flush()
        try await phone.join()
        await results.send()
        #expect(server.posts.isEmpty)
    }

    @Test func theUserIsAskedOnceAndNotOnTheFirstDay() async throws {
        #expect(!results.mayAsk && !results.isShown)
        results.opened()
        try await eventually { results.state.takes == true }
        #expect(!results.mayAsk && results.isShown)
        phone.clock.time += ScanResults.calm - 1
        #expect(!results.mayAsk)
        phone.clock.time += 1
        #expect(results.mayAsk)
        results.say(false)
        #expect(!results.mayAsk)
        phone.restart()
        phone.clock.time += 10 * ScanResults.calm
        phone.results.opened()
        try await settle()
        #expect(!phone.results.mayAsk && server.requests("GET /server").count == 1)
    }

    @Test func afterAYesTheUserIsNotAskedAgain() async throws {
        results.opened()
        phone.clock.time += ScanResults.calm
        try await phone.join()
        #expect(!results.mayAsk)
        phone.restart()
        #expect(!phone.results.mayAsk && phone.results.isOn)
    }

    /// An older server doesn't say, and one that takes none says so.
    @Test(arguments: [Bool?.none, false])
    func aServerThatTakesNoneIsSentNothing(receiving: Bool?) async throws {
        server.change { $0.receiving = receiving }
        for _ in 0..<3 {
            results.opened()
            try await eventually { results.isClosed }
            try await settle()
            phone.clock.time += ScanResults.look
        }
        phone.confirmedScan()
        await stir(phone)
        #expect(!results.mayAsk && !results.isShown && results.isClosed)
        #expect(server.private_.isEmpty)
    }

    @Test func theServerIsAskedAtMostOnceADay() async throws {
        results.opened()
        try await eventually { results.state.takes == true }
        phone.clock.time += ScanResults.look - 1
        results.opened()
        try await settle()
        #expect(server.requests("GET /server").count == 1)
        phone.clock.time += 1
        results.opened()
        try await eventually { server.requests("GET /server").count == 2 }
    }

    @Test func afterARestartItIsStillOnAndNothingIsSentAgain() async throws {
        try await phone.join()
        let stamp = phone.confirmedScan()
        await results.send()
        let id = phone.id(stamp), pile = results.pile
        phone.restart()
        #expect(phone.results.isOn && phone.results.pile == pile && phone.log.pile == pile?.uuidString && phone.results.state.count == 1)
        await phone.results.send()
        #expect(server.posts.count == 1)
        phone.log.undone(stamp: stamp)
        await phone.results.send()
        #expect(server.sentScans.map { $0["id"] as? String } == [id, id])
    }

    @Test func aDamagedStateIsNoYesAndNothingFromBeforeIsSent() async throws {
        try await phone.join()
        phone.confirmedScan()
        try Data("{".utf8).write(to: phone.file)
        phone.restart()
        #expect(!phone.results.isOn && phone.log.pile == nil)
        await phone.results.send()
        phone.results.opened()
        try await eventually { phone.results.state.takes == true }
        phone.clock.time += ScanResults.calm
        #expect(phone.results.mayAsk)
        try await phone.join()
        await phone.results.send()
        #expect(server.posts.isEmpty)
    }

    @Test func aYesThatCannotBeWrittenTurnsNothingOn() async throws {
        // A folder where the file belongs, so that it can't be written.
        try FileManager.default.createDirectory(at: phone.file.appending(path: "in-the-way"), withIntermediateDirectories: true)
        results.say(true)
        phone.confirmedScan()
        try await settle()
        await results.send()
        #expect(!results.isOn && results.state.answer == nil && phone.log.pile == nil)
        #expect(server.private_.isEmpty)
    }

    @Test func aNoThatCannotBeWrittenStillCounts() async throws {
        try FileManager.default.createDirectory(at: phone.file.appending(path: "in-the-way"), withIntermediateDirectories: true)
        results.say(false)
        #expect(results.state.answer == false && !results.isOn)
        phone.restart()
        #expect(!phone.results.isOn && server.private_.isEmpty)
    }

#if os(macOS)
    /// As on a full phone: nothing new can be written, but a file can be deleted.
    @Test func aYesThatIsTakenBackStaysTakenBackWhenNothingCanBeWritten() async throws {
        try await phone.join()
        try await settle()
        try chmod("+a", "everyone deny add_file,add_subdirectory", phone.folder)
        defer { try? chmod("-N", nil, phone.folder) }
        results.say(false)
        #expect(!results.isOn && phone.log.pile == nil)
        phone.restart()
        #expect(!phone.results.isOn && phone.log.pile == nil)
    }

    private func chmod(_ flag: String, _ rule: String?, _ url: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/chmod")
        process.arguments = [flag] + [rule, url.path].compactMap { $0 }
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }
#endif

    @Test func stoppingWhileARequestIsOnItsWayEndsIt() async throws {
        try await phone.join()
        for _ in 0..<60 { phone.confirmedScan() }
        server.hold("POST /me/scans")
        let sending = Task { await results.send() }
        try await eventually { server.change { $0.waiting } == 1 }
        results.stop()
        #expect(phone.log.pile == nil)
        let stopped = results.state
        server.release()
        await sending.value
        results.say(false)
        results.say(true)
        await stir(phone)
        #expect(await results.deleteAll() == false)
        try await settle()
        #expect(phone.log.pile == nil && results.state == stopped)
        #expect(server.sentBatches.map(\.count) == [50] && server.requests("DELETE /me/scans").isEmpty)
    }
}

/// A yes and a scan are one user's, also on a phone where the log is shared.
@Suite(.serialized) struct ScanResultsWhoseTests {
    private let server = ScanServer()
    private let scans = Collector.temporary()
    private let store: AccountStore

    init() {
        store = AccountStore(folder: Collector.temporary(), keys: KeysInMemory(), transport: server.transport)
    }

    private func signIn(_ name: String) throws -> (phone: Collector, connection: ServerConnection, folder: URL) {
        let session = ServerSession(key: "key-\(name)", user: ServerUser(id: name, username: name))
        let account = try store.signIn(session, to: ServerAddress("cards.example.org")!)
        let connection = store.connection(for: account), folder = store.scansFolder(of: account)
        return (Collector(server, user: name, scans: scans, folder: folder, connection: connection), connection, folder)
    }

    @Test func nothingOfOneUsersIsEverSentAsAnothers() async throws {
        let mira = try signIn("mira")
        try await mira.phone.join()
        let miras = [mira.phone.confirmedScan(), mira.phone.scan(eevee)]
        mira.phone.log.flush()
        mira.phone.results.stop()
        try store.signOut(mira.connection)
        #expect(!FileManager.default.fileExists(atPath: mira.folder.appending(path: "results.json").path))

        let otto = try signIn("otto")
        #expect(!otto.phone.results.isOn && otto.phone.log.pile == nil)
        await stir(otto.phone)
        otto.phone.log.corrected(heracross, stamp: miras[1])
        try await settle()
        try await otto.phone.join()
        await otto.phone.results.send()
        #expect(server.posts.isEmpty && server.user("otto").scans.isEmpty)

        let ottos = otto.phone.confirmedScan(heracross)
        await otto.phone.results.send()
        #expect(server.sentScans.map { $0["id"] as? String } == [otto.phone.id(ottos)])
        #expect(server.posts.map(\.user) == ["otto"] && server.user("mira").scans.isEmpty)
        otto.phone.results.stop()
        try store.signOut(otto.connection)

        // Mira again, on a new account: her yes is gone, and so is what she had not sent.
        let again = try signIn("mira")
        #expect(!again.phone.results.isOn && again.phone.results.state == ScanResultsState())
        await stir(again.phone)
        try await again.phone.join()
        await again.phone.results.send()
        #expect(server.posts.count == 1 && server.faults.isEmpty)
    }
}
