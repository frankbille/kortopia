import Foundation
import KortopiaKit
import Observation
import Synchronization
import Testing
@testable import AppLogic

/// What one side puts in and the other waits for, so that nothing here waits for a time.
nonisolated final class Mailbox<Item: Sendable>: Sendable {
    private let state = Mutex<(items: [Item], waiting: CheckedContinuation<Item, Never>?)>(([], nil))

    /// Items not yet taken.
    var count: Int { state.withLock { $0.items.count } }

    func put(_ item: Item) {
        let waiting = state.withLock { state -> CheckedContinuation<Item, Never>? in
            guard let waiting = state.waiting else {
                state.items.append(item)
                return nil
            }
            state.waiting = nil
            return waiting
        }
        waiting?.resume(returning: item)
    }

    func take() async -> Item {
        await withCheckedContinuation { continuation in
            let item = state.withLock { state -> Item? in
                if state.items.isEmpty {
                    state.waiting = continuation
                    return nil
                }
                return state.items.removeFirst()
            }
            if let item { continuation.resume(returning: item) }
        }
    }
}

/// One sleep of the model, which goes on when the test wakes it.
private nonisolated struct Nap: Sendable {
    let duration: Duration
    let alarm: AsyncStream<Void>.Continuation
    func wake() { alarm.finish() }
}

/// One exchange with the server, which ends as the test says.
private nonisolated struct Call: Sendable {
    let scope: SyncEngine.Scope
    let answer: AsyncStream<(any Error)?>.Continuation
    func succeed() { answer.yield(nil); answer.finish() }
    func fail(_ error: any Error) { answer.yield(error); answer.finish() }
}

private struct Rig {
    let portfolio: Portfolio
    let naps = Mailbox<Nap>()
    let calls = Mailbox<Call>()
    let model: SyncModel

    /// - Parameter answering: every exchange succeeds at once. It is still among the calls.
    init(_ database: PortfolioDatabase? = nil, defaults: UserDefaults? = nil, answering: Bool = false) throws {
        let portfolio = AppLogicTests.portfolio(try database ?? SampleData.empty())
        let naps = naps, calls = calls
        self.portfolio = portfolio
        model = SyncModel(portfolio: portfolio, defaults: defaults, sleep: { duration in
            let (stream, alarm) = AsyncStream<Void>.makeStream()
            naps.put(Nap(duration: duration, alarm: alarm))
            for await _ in stream {}
            try Task.checkCancellation()
        }, exchange: { scope in
            let (stream, answer) = AsyncStream<(any Error)?>.makeStream()
            calls.put(Call(scope: scope, answer: answer))
            if answering { return }
            for await error in stream {
                if let error { throw error }
            }
        })
    }

    /// Waits for what the model tells the screens.
    func until(_ condition: () -> Bool) async {
        while !condition() {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = condition() } onChange: { continuation.resume() }
            }
        }
    }

    /// The next exchange ends like this, and the model has heard of it.
    @discardableResult
    func answer(_ error: (any Error)? = nil) async -> SyncEngine.Scope {
        let call = await calls.take()
        if let error { call.fail(error) } else { call.succeed() }
        await until { !model.running }
        return call.scope
    }

    /// One run asked for by the test.
    func sync(_ scope: SyncEngine.Scope = .everything, _ error: (any Error)? = nil) async {
        let run = Task { await model.sync(scope) }
        let call = await calls.take()
        if let error { call.fail(error) } else { call.succeed() }
        await run.value
    }
}

private func defaults() -> (UserDefaults, () -> Void) {
    let name = "AppLogicTests-\(UUID().uuidString)"
    return (UserDefaults(suiteName: name)!, { UserDefaults.standard.removePersistentDomain(forName: name) })
}

@Suite(.timeLimit(.minutes(1)))
struct SyncModelTests {
    /// What is said before the cards are removed from the phone.
    @Test func whatSigningOutWouldLose() async throws {
        let rig = try Rig()
        #expect(rig.model.loss == .unknown) // the server hasn't been asked
        await rig.sync()
        #expect(rig.model.loss == .nothing)
        rig.portfolio.add(card(), version: "normal")
        #expect(rig.model.loss == .cards(1))
        for error in [ServerError.noAnswer, .signedOut] {
            let rig = try Rig()
            await rig.sync()
            await rig.sync(.everything, error)
            #expect(rig.model.loss == .unknown)
        }
    }

    @Test func openedAsksForEverything() async throws {
        let rig = try Rig()
        #expect(!rig.model.running && rig.model.updated == nil)
        rig.model.opened()
        let call = await rig.calls.take()
        #expect(call.scope == .everything)
        #expect(rig.model.running)
        call.succeed()
        await rig.until { !rig.model.running }
        #expect(rig.model.updated != nil && rig.model.trouble == nil && !rig.model.signedOut)
        #expect(rig.calls.count == 0 && rig.naps.count == 0)
    }

    @Test func manyChangesInARowAreOneRunAfterThePause() async throws {
        let rig = try Rig()
        for _ in 0..<5 { rig.portfolio.add(card(), version: "normal") }
        var naps: [Nap] = []
        for _ in 0..<5 { naps.append(await rig.naps.take()) }
        #expect(naps.allSatisfy { $0.duration == SyncModel.pause })
        #expect(rig.calls.count == 0) // not before the pause is over
        for nap in naps { nap.wake() }
        #expect(await rig.answer() == .portfolio)
        #expect(rig.calls.count == 0)
        #expect(rig.model.updated == nil) // only everything makes it up to date
    }

    @Test func afterAFailedEverythingAChangeStartsEverything() async throws {
        let rig = try Rig()
        rig.model.opened()
        #expect(await rig.answer(ServerError.noAnswer) == .everything)
        let retry = await rig.naps.take()
        rig.portfolio.add(card(), version: "normal")
        let pause = await rig.naps.take()
        #expect(pause.duration == SyncModel.pause)
        retry.wake() // cancelled by the change
        pause.wake()
        #expect(await rig.answer() == .everything)
        #expect(rig.calls.count == 0)
        #expect(rig.model.updated != nil)
        // All has come, so the next change sends only itself.
        rig.portfolio.add(card(), version: "normal")
        await rig.naps.take().wake()
        #expect(await rig.answer() == .portfolio)
    }

    @Test func aFailedChangeIsTriedAgainAsAChange() async throws {
        let rig = try Rig()
        rig.model.opened()
        await rig.answer()
        rig.portfolio.add(card(), version: "normal")
        await rig.naps.take().wake()
        #expect(await rig.answer(ServerError.noAnswer) == .portfolio)
        await rig.naps.take().wake()
        #expect(await rig.answer() == .portfolio)
    }

    @Test func triesAgainLessAndLessOftenUntilClosed() async throws {
        let rig = try Rig()
        let retries = SyncModel.retries
        rig.model.opened()
        for expected in [retries[0], retries[1], retries[2], retries[2]] {
            #expect(await rig.answer(ServerError.noAnswer) == .everything)
            let nap = await rig.naps.take()
            #expect(nap.duration == expected)
            nap.wake()
        }
        await rig.answer(ServerError.noAnswer)
        let last = await rig.naps.take()
        await rig.model.closed() // nothing unsent
        last.wake()
        #expect(rig.calls.count == 0)
        // Opened again, it starts from the beginning.
        rig.model.opened()
        await rig.answer(ServerError.noAnswer)
        #expect(await rig.naps.take().duration == retries[0])
    }

    @Test func successStartsTheRetriesAllOver() async throws {
        let rig = try Rig()
        rig.model.opened()
        await rig.answer(ServerError.noAnswer)
        await rig.naps.take().wake()
        await rig.answer(ServerError.noAnswer)
        await rig.naps.take().wake()
        await rig.answer()
        rig.portfolio.add(card(), version: "normal")
        await rig.naps.take().wake()
        await rig.answer(ServerError.noAnswer)
        #expect(await rig.naps.take().duration == SyncModel.retries[0])
    }

    @Test func noRetriesWhenTheAppIsNotOpen() async throws {
        let rig = try Rig()
        await rig.sync(.everything, ServerError.noAnswer)
        #expect(rig.model.trouble == .noAnswer)
        #expect(rig.naps.count == 0 && rig.calls.count == 0)
    }

    @Test func saysHowItWent() async throws {
        let rig = try Rig()
        await rig.sync(.everything, ServerError.noAnswer)
        #expect(rig.model.trouble == .noAnswer && !rig.model.signedOut)
        await rig.sync(.everything, ServerError.refused(status: 500, code: nil))
        #expect(rig.model.trouble == .failed)
        await rig.sync(.everything, ServerError.unreadable)
        #expect(rig.model.trouble == .failed)
        await rig.sync(.everything, CocoaError(.fileWriteOutOfSpace))
        #expect(rig.model.trouble == .noRoom)
        await rig.sync(.everything, CancellationError())
        #expect(rig.model.trouble == .noRoom && rig.model.updated == nil) // says nothing either way
        await rig.sync(.everything, ServerError.signedOut)
        #expect(rig.model.signedOut && rig.model.trouble == nil && !rig.model.running)
        await rig.sync()
        #expect(!rig.model.signedOut && rig.model.trouble == nil && rig.model.updated != nil)
    }

    @Test func whenSignedOutChangesWaitUntilSignedInAgain() async throws {
        let rig = try Rig()
        rig.model.opened()
        await rig.answer(ServerError.signedOut)
        #expect(rig.model.signedOut)
        rig.portfolio.add(card(), version: "normal")
        await rig.model.closed() // and nothing is sent
        #expect(rig.naps.count == 0 && rig.calls.count == 0)
        rig.model.signedInAgain()
        #expect(!rig.model.signedOut)
        #expect(await rig.answer() == .everything)
        #expect(rig.naps.count == 0 && rig.calls.count == 0)
    }

    @Test func leavingSendsOnlyWhenSomethingIsUnsent() async throws {
        let rig = try Rig(answering: true)
        await rig.model.closed()
        #expect(rig.calls.count == 0)
        rig.portfolio.add(card(), version: "normal")
        let pause = await rig.naps.take()
        await rig.model.closed() // without waiting for the pause
        #expect(rig.calls.count == 1)
        #expect(await rig.calls.take().scope == .portfolio)
        pause.wake()
        #expect(rig.calls.count == 0)
    }

    @Test func leavingWithoutADatabaseSendsNothing() async throws {
        let calls = Mailbox<SyncEngine.Scope>()
        let model = SyncModel(portfolio: Portfolio(catalog: .inMemory()) { throw PortfolioError.damaged }) { calls.put($0) }
        #expect(!model.isFirst)
        await model.closed()
        #expect(calls.count == 0)
    }

    @Test func firstUntilThePortfolioHasCome() throws {
        #expect(try Rig(.inMemory()).model.isFirst)
        #expect(try !Rig().model.isFirst)
    }

    @Test func signingOutAsksForNothingMore() async throws {
        let (saved, remove) = defaults()
        defer { remove() }
        let rig = try Rig(defaults: saved, answering: true)
        await rig.model.sync()
        _ = await rig.calls.take()
        #expect(!saved.dictionaryRepresentation().filter { $0.key == "syncUpdated" }.isEmpty)
        rig.portfolio.add(card(), version: "normal")
        let pause = await rig.naps.take()
        rig.model.stop()
        #expect(saved.object(forKey: "syncUpdated") == nil)
        pause.wake()
        rig.portfolio.add(card(), version: "normal")
        await rig.model.sync()
        await rig.model.closed()
        rig.model.opened()
        rig.model.signedInAgain()
        await rig.model.sync(.portfolio)
        #expect(rig.calls.count == 0 && rig.naps.count == 0)
    }

    @Test func aRunThatEndsAfterSigningOutSavesNothing() async throws {
        let (saved, remove) = defaults()
        defer { remove() }
        let rig = try Rig(defaults: saved)
        let run = Task { await rig.model.sync() }
        let call = await rig.calls.take()
        rig.model.stop()
        call.succeed()
        await run.value
        #expect(rig.model.updated == nil && saved.object(forKey: "syncUpdated") == nil)
        #expect(!rig.model.running)
    }

    @Test func saysWhenThereMayBeAnAnswerAgain() async throws {
        let rig = try Rig()
        var reached = 0
        rig.model.reachable = { reached += 1 }
        await rig.sync()
        #expect(reached == 0)
        await rig.sync(.everything, ServerError.noAnswer)
        await rig.sync()
        #expect(reached == 1)
        rig.model.connected()
        #expect(reached == 2)
        #expect(rig.calls.count == 0 && rig.naps.count == 0) // nothing was wrong
    }

    @Test func aConnectionTriesAgainAtOnce() async throws {
        let rig = try Rig()
        rig.model.opened()
        await rig.answer(ServerError.noAnswer)
        await rig.naps.take().wake()
        await rig.answer(ServerError.noAnswer)
        let waiting = await rig.naps.take()
        rig.model.connected()
        #expect(await rig.answer(ServerError.noAnswer) == .everything)
        #expect(await rig.naps.take().duration == SyncModel.retries[0])
        waiting.wake()
        #expect(rig.calls.count == 0)
    }

    @Test func aConnectionDoesNothingForAnAppThatIsAway() async throws {
        let rig = try Rig()
        var reached = 0
        rig.model.reachable = { reached += 1 }
        await rig.sync(.everything, ServerError.noAnswer)
        rig.model.connected()
        #expect(reached == 1 && rig.calls.count == 0)
    }

    @Test func whatTheServerIsStillWorkingOutIsAskedForAgain() async throws {
        let rig = try Rig()
        var behind = true
        rig.model.behind = { behind }
        rig.model.opened()
        for expected in SyncModel.retries {
            #expect(await rig.answer() == .everything)
            let nap = await rig.naps.take()
            #expect(nap.duration == expected && rig.model.trouble == nil)
            nap.wake()
        }
        // It isn't asked for ever.
        #expect(await rig.answer() == .everything)
        #expect(rig.naps.count == 0)
        rig.model.opened()
        #expect(await rig.answer() == .everything)
        behind = false
        await rig.naps.take().wake()
        #expect(await rig.answer() == .everything)
        #expect(rig.naps.count == 0 && rig.calls.count == 0)
    }

    @Test func rememberedWhenItWasLastUpToDate() async throws {
        let (saved, remove) = defaults()
        defer { remove() }
        let rig = try Rig(defaults: saved)
        await rig.sync(.portfolio)
        #expect(rig.model.updated == nil)
        await rig.sync()
        let updated = try #require(rig.model.updated)
        #expect(try Rig(defaults: saved).model.updated == updated)
        await rig.sync(.everything, ServerError.noAnswer)
        #expect(rig.model.updated == updated)
    }
}
