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
        /// The server refuses, or the phone can't save.
        case failed
    }

    /// The session has ended. All goes on working, and changes wait until the user has signed in again.
    private(set) var signedOut = false
    private(set) var running = false
    /// Why the latest try didn't succeed.
    private(set) var trouble: Trouble?
    /// When everything was last up to date.
    private(set) var updated: Date? { didSet { defaults?.set(updated, forKey: Self.key) } }

    /// Many changes in a row are sent together.
    static let pause: Duration = .seconds(1)
    /// Until the next try, while the app is open and something waits.
    static let retry: Duration = .seconds(60)
    private static let key = "syncUpdated"

    @ObservationIgnored private let portfolio: Portfolio
    @ObservationIgnored private let exchange: @Sendable (SyncEngine.Scope) async throws -> Void
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var runs = 0
    /// The app is what the user sees.
    @ObservationIgnored private var open = false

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

    /// Nothing has ever come, so that the screens can say so rather than look empty.
    var isFirst: Bool { !portfolio.complete }

    /// The app was opened, or came back to the front.
    func opened() {
        open = true
        start(.everything)
    }

    /// The app is leaving. What waits is sent at once.
    func closed() async {
        open = false
        waiting?.cancel()
        if (portfolio.unsent ?? 0) > 0 { await sync(.portfolio) }
    }

    /// There is a connection again.
    func connected() { if open, trouble != nil { start(.everything) } }

    func signedInAgain() {
        signedOut = false
        start(.everything)
    }

    /// The user signs out: nothing more is asked for.
    func stop() {
        open = false
        waiting?.cancel()
        portfolio.changed = {}
        defaults?.removeObject(forKey: Self.key)
    }

    private func portfolioChanged() { start(.portfolio, after: Self.pause) }

    private func start(_ scope: SyncEngine.Scope, after pause: Duration? = nil) {
        waiting?.cancel()
        waiting = Task { [sleep] in
            if let pause {
                guard (try? await sleep(pause)) != nil else { return }
            }
            guard !Task.isCancelled else { return }
            // Not to be cancelled with the pause: a change made meanwhile only begins a new one.
            Task { await sync(scope) }
        }
    }

    /// Returns when it is done, for pulling to refresh.
    func sync(_ scope: SyncEngine.Scope = .everything) async {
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
        switch result {
        case .success:
            trouble = nil
            signedOut = false
            if scope == .everything { updated = Date() }
        case .failure(is CancellationError): break
        case .failure(ServerError.signedOut):
            trouble = nil
            signedOut = true
        case .failure(let error):
            trouble = error as? ServerError == .noAnswer ? .noAnswer : .failed
            // Also without a sign that the connection is back: it may be the server that was away.
            if open { start(.everything, after: Self.retry) }
        }
    }

    /// Tells `connected` when there is a connection after there was none. For as long as the task runs.
    func watchConnection() async {
        var before = true
        for await path in NWPathMonitor() {
            let now = path.status == .satisfied
            if now, !before { connected() }
            before = now
        }
    }
}
