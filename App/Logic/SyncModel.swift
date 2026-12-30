import Foundation
import KortopiaKit
import Network
import Observation

/// Decides when the phone and the server exchange what is new, and says how it went. The scanner and the screens never wait for it.
@Observable
final class SyncModel {
    enum Trouble: Equatable {
        /// No connection, or the server is down. It goes on by itself.
        case noAnswer
        /// The phone is full.
        case noRoom
        /// The server refuses, or the phone can't save.
        case failed
    }

    /// The session has ended. All goes on working, and changes wait until the user has signed in again.
    private(set) var signedOut = false
    private(set) var running = false
    /// Why the latest try didn't succeed.
    private(set) var trouble: Trouble?
    /// The latest try succeeded, so the server has what isn't waiting here.
    private var agreed = false
    /// When everything was last up to date.
    private(set) var updated: Date?

    /// Many changes in a row are sent together.
    static let pause: Duration = .seconds(1)
    /// Until the next try while the app is open, for the first, the second and all later failures in a row.
    static let retries: [Duration] = [.seconds(3), .seconds(15), .seconds(60)]
    private static let key = "syncUpdated"

    /// There may be an answer again after there was none.
    @ObservationIgnored var reachable: () -> Void = {}
    /// Something that belongs with what came just now is still on its way at the server.
    @ObservationIgnored var behind: () -> Bool = { false }
    @ObservationIgnored private let portfolio: Portfolio
    @ObservationIgnored private let exchange: @Sendable (SyncEngine.Scope) async throws -> Void
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var runs = 0
    @ObservationIgnored private var failures = 0
    /// How many times in a row it has asked again because of `behind`.
    @ObservationIgnored private var again = 0
    /// Everything is to be asked for, and hasn't all come: the next run is of everything, also when it is a change that starts it.
    @ObservationIgnored private var all = false
    /// The app is what the user sees.
    @ObservationIgnored private var open = false
    @ObservationIgnored private var stopped = false

    /// - Parameter exchange: `SyncEngine.sync`.
    init(portfolio: Portfolio, defaults: UserDefaults? = nil, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         exchange: @escaping @Sendable (SyncEngine.Scope) async throws -> Void) {
        self.portfolio = portfolio
        self.defaults = defaults
        self.sleep = sleep
        self.exchange = exchange
        updated = defaults?.object(forKey: Self.key) as? Date
        portfolio.changed = { [weak self] in self?.portfolioChanged() }
    }

    /// The portfolio has never come, so that the screens can say so rather than look empty.
    var isFirst: Bool { !portfolio.complete && portfolio.available }

    /// What signing out, which removes the cards from the phone, would lose.
    enum Loss: Equatable {
        case nothing
        case cards(Int)
        /// The server hasn't answered, so it can't be said that it has the cards.
        case unknown
    }

    var loss: Loss {
        guard let unsent = portfolio.unsent else { return .unknown }
        return unsent > 0 ? .cards(unsent) : agreed && !signedOut ? .nothing : .unknown
    }

    // MARK: What happens to the app

    /// It was opened, or came back to the front.
    func opened() {
        open = true
        failures = 0
        start(.everything)
    }

    /// It is leaving the front. Returns when what waits has been sent, or couldn't be.
    func closed() async {
        open = false
        waiting?.cancel()
        if !signedOut, (portfolio.unsent ?? 0) > 0 { await sync(.portfolio) }
    }

    /// There is a connection again.
    func connected() {
        reachable()
        guard open, trouble != nil else { return }
        failures = 0
        start(.everything)
    }

    func signedInAgain() {
        signedOut = false
        failures = 0
        start(.everything)
    }

    /// The user signs out: nothing more is asked for.
    func stop() {
        stopped = true
        open = false
        waiting?.cancel()
        portfolio.changed = {}
        defaults?.removeObject(forKey: Self.key)
    }

    private func portfolioChanged() {
        // It is saved, and is sent after the user has signed in.
        if !signedOut { start(.portfolio, after: Self.pause) }
    }

    // MARK: Asking the server

    private func start(_ scope: SyncEngine.Scope, after pause: Duration? = nil) {
        if scope == .everything { all = true }
        waiting?.cancel()
        waiting = Task { [sleep] in
            if let pause {
                guard (try? await sleep(pause)) != nil else { return }
            }
            guard !Task.isCancelled else { return }
            // Not cancelled together with the pause: a change made meanwhile only begins a new one.
            Task { await sync(scope) }
        }
    }

    /// Returns when it is done, for pulling to refresh.
    func sync(_ scope: SyncEngine.Scope = .everything) async {
        guard !stopped else { return }
        let scope = all ? .everything : scope
        all = scope == .everything
        runs += 1
        running = true
        // Behind the camera and everything the user does, also when somebody waits for it.
        let result = await Task.detached(priority: .utility) { [exchange] in
            do {
                try await exchange(scope)
                return Result<Void, any Error>.success(())
            } catch {
                return .failure(error)
            }
        }.value
        runs -= 1
        running = runs > 0
        guard !stopped else { return }
        switch result {
        case .success:
            agreed = true
            failures = 0
            signedOut = false
            if trouble != nil {
                trouble = nil
                reachable()
            }
            if scope == .everything {
                all = false
                updated = Date()
                defaults?.set(updated, forKey: Self.key)
                if open, behind(), again < Self.retries.count {
                    start(.everything, after: Self.retries[again])
                    again += 1
                } else {
                    again = 0
                }
            }
        case .failure(is CancellationError): break
        case .failure(ServerError.signedOut):
            agreed = false
            trouble = nil
            signedOut = true
        case .failure(let error):
            agreed = false
            trouble = error as? ServerError == .noAnswer ? .noAnswer : error.isOutOfSpace ? .noRoom : .failed
            // Also without a sign that the connection is back: it may be the server that was away.
            if open { start(scope, after: Self.retries[min(failures, Self.retries.count - 1)]) }
            failures += 1
        }
    }

    /// Calls `connected` when there is a connection after there was none, for as long as the task runs.
    func watchConnection() async {
        var before = true
        for await path in NWPathMonitor() {
            let now = path.status == .satisfied
            if now, !before { connected() }
            before = now
        }
    }
}
