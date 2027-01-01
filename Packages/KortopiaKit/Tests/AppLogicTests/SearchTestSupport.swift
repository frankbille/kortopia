import Foundation
import KortopiaKit
import Synchronization
import Testing
@testable import AppLogic

/// A signal a test closure can raise, also from a detached task.
nonisolated final class Flag: Sendable {
    private let raised = Mutex(false)
    var value: Bool { raised.withLock { $0 } }
    func raise() { raised.withLock { $0 = true } }
}

/// A gate a test opens: a closure waits at it until the test opens it. Once open, it stays open.
nonisolated final class Gate: Sendable {
    private struct State { var opened = false, continuation: CheckedContinuation<Void, Never>? }
    private let state = Mutex(State())

    func wait() async {
        await withCheckedContinuation { continuation in
            let resume = state.withLock { state -> Bool in
                if state.opened { return true }
                state.continuation = continuation
                return false
            }
            if resume { continuation.resume() }
        }
    }

    func open() {
        let continuation = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.opened = true
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume()
    }
}

/// Waits until the condition holds, and says so when it does not in time.
func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<1000 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting for the search")
}

/// Searches again and again until the answer satisfies the condition, and says whether it did in time.
func searchUntil(_ search: CardSearch, _ text: String, where condition: ([SavedCard]) -> Bool) async -> Bool {
    for _ in 0..<200 {
        await search.search(text)
        if condition(search.cards) { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return false
}
