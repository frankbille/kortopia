import CardScanner
import Foundation
import KortopiaKit
import Observation

/// Sends what came of scans to the server, for the user who said yes to it. **Never a picture**, and nothing at all without the yes.
///
/// It is only ever about the scans of `ScanResultsState.Pile`. What it does happens while nothing is scanned, by itself and beside the sync, and nobody
/// is told when it doesn't work: it goes on another time.
@Observable
final class ScanResults {
    /// In one request.
    static let batch = 50
    /// Until the server is asked again whether it takes any.
    static let look: TimeInterval = 86_400
    /// The user has had the app for this long before they are asked.
    static let calm: TimeInterval = 86_400
    /// So many pictures in a row that the scanner couldn't look at, and the rest waits for another time.
    static let failures = 3

    private(set) var state: ScanResultsState
    private(set) var deleting = false
    @ObservationIgnored private let file: ScanResultsFile?
    @ObservationIgnored private let log: ScanLog?
    @ObservationIgnored private let server: ServerConnection?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var replaying = false
    /// Rises when what is on its way isn't to be gone on with: nothing more is sent, and an answer that comes says nothing any more.
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var stopped = false

    /// - Parameter folder: `AccountStore.scansFolder`.
    init(folder: URL, log: ScanLog, server: ServerConnection, now: @escaping () -> Date = Date.init) {
        file = ScanResultsFile(folder: folder)
        (self.log, self.server, self.now) = (log, server, now)
        state = file?.read() ?? ScanResultsState()
        mark()
    }

    /// The sample data, which is sent nowhere.
    init(sample: ScanResultsState) {
        (file, log, server, now) = (nil, nil, nil, Date.init)
        state = sample
    }

    var isOn: Bool { state.answer == true }
    /// The server takes none at the moment.
    var isClosed: Bool { state.takes == false }
    /// There is something to choose or to see. Without a yes that is up to the server.
    var isShown: Bool { state.takes == true || isOn || state.count > 0 }
    /// The user may be asked, if it is a good moment. Only once, and not in their first day.
    var mayAsk: Bool {
        guard state.answer == nil, state.takes == true, let since = state.since else { return false }
        return now().timeIntervalSince(since) >= Self.calm
    }

    // MARK: What the user says

    func say(_ yes: Bool) {
        guard !stopped, yes != state.answer else { return }
        cancel()
        state.answer = yes
        if !save() {
            // Then nothing is saved at all, which also is no: never a yes that the user has taken back, or one that isn't there tomorrow.
            file?.delete()
            state = ScanResultsState(answer: yes ? nil : false, since: state.since, takes: state.takes, looked: state.looked, count: state.count)
        }
        mark()
        if isOn { Task { await meet() } }
    }

    /// Deletes everything that the server has, also from the user's other devices. False if it couldn't be done, or nobody knows.
    func deleteAll() async -> Bool {
        guard !stopped, !deleting, let server else { return false }
        deleting = true
        defer { deleting = false }
        cancel()
        // If the answer doesn't come, the number is an old one. The server says so the next time, and nothing from before is sent then either.
        guard let answer = try? await server.deleteScans(), !stopped else { return false }
        // What was begun meanwhile was about the old ones. What the user has said meanwhile still counts.
        cancel()
        begin(answer, new: true)
        return true
    }

    // MARK: When

    /// The app was opened, and the scanner is ready.
    func opened() {
        guard !stopped else { return }
        if state.since == nil {
            state.since = now()
            save()
        }
        // Whoever said no isn't asked again, so there is nothing to find out.
        guard state.answer != false else { return }
        if let looked = state.looked, (0..<Self.look).contains(now().timeIntervalSince(looked)) { return }
        Task { await findOut() }
    }

    /// The settings were opened, where the user can see how many there are.
    func refresh() async {
        await findOut()
        if isOn { await meet() }
    }

    /// Sends what is due. For when nothing is scanned.
    func send() async {
        if let running { return await running.value }
        let task = Task { await sendAll(turn) }
        running = task
        await task.value
        if running == task { running = nil }
    }

    /// The user signs out: nothing more is sent.
    func stop() {
        stopped = true
        cancel()
        log?.pile = nil
    }

    private func cancel() {
        turn += 1
        running?.cancel()
        running = nil
    }

    /// Looked at again right before anything is sent.
    private func maySend(_ mine: Int) -> Bool { !stopped && isOn && mine == turn && state.takes != false }

    // MARK: What the server says

    private func findOut() async {
        guard !stopped, !looking, let server else { return }
        looking = true
        defer { looking = false }
        guard let takes = try? await server.takesScanResults(), !stopped else { return }
        (state.takes, state.looked) = (takes, now())
        save()
    }

    /// Gets the number of the collection. Scans are only marked when it is known.
    private func meet() async {
        let mine = turn
        guard !stopped, isOn, let server, let answer = try? await server.scanCollection(), mine == turn, !stopped, isOn else { return }
        begin(answer, new: false)
    }

    /// - Parameter new: all that was scanned until now is to be forgotten, whatever the number is.
    private func begin(_ answer: ScanCollection, new: Bool) {
        (state.takes, state.looked, state.count, state.keptDays) = (answer.receiving, now(), answer.scans, answer.keptDays)
        if new || state.pile?.collection != answer.collection { state.begin(isOn ? .init(collection: answer.collection) : nil) }
        save()
        mark()
    }

    private func mark() { log?.pile = isOn && !stopped ? state.pile?.id.uuidString : nil }

    /// False if the phone is full.
    @discardableResult
    private func save() -> Bool {
        guard let file else { return true }
        return (try? file.write(state)) != nil
    }

    // MARK: Sending

    private func sendAll(_ mine: Int) async {
        guard maySend(mine) else { return }
        guard let pile = state.pile else { return await meet() }
        state.forgetOld(at: now())
        let due = state.due(await scans(of: pile), at: now())
        var rest = due.compactMap { scan in SentScan(scan, of: pile).map { (scan.frame, scan.revision, $0) } }[...]
        var size = Self.batch
        // Those that the server can't have from before.
        var new = Set<String>()
        while !rest.isEmpty {
            let some = rest.prefix(size)
            // Should the answer get lost, the server may have it. Then it also has to hear if the answer is taken back.
            for (frame, _, _) in some where state.taken[frame] == nil {
                new.insert(frame)
                state.taken[frame] = 0
            }
            func refuse(_ frame: String, _ revision: Int) {
                state.refused[frame] = revision
                if new.contains(frame) { state.taken[frame] = nil }
            }
            guard maySend(mine), save(), let server else { return }
            switch await outcome(mine, { try await server.send(some.map(\.2), to: pile.collection) }) {
            case .taken(let refused):
                for (frame, revision, scan) in some {
                    if refused[scan.id] == nil { state.taken[frame] = revision } else { refuse(frame, revision) }
                }
            case .never: for (frame, revision, _) in some { refuse(frame, revision) }
            case .tooLarge where some.count > 1:
                size = some.count / 2
                continue
            case .tooLarge: for (frame, revision, _) in some { refuse(frame, revision) }
            case .later: return
            }
            save()
            rest = rest.dropFirst(some.count)
        }
    }

    private enum Outcome {
        /// All but these, by their id, with why.
        case taken(refused: [String: String])
        /// The server will never take the same.
        case never
        case tooLarge
        /// Nothing more can be sent now.
        case later
    }

    /// Sends something, and does what the server says when it doesn't take it.
    private func outcome(_ mine: Int, _ send: () async throws -> TakenScans) async -> Outcome {
        do {
            let answer = try await send()
            guard mine == turn, !stopped else { return .later }
            state.count = answer.scans
            return .taken(refused: Dictionary(answer.refused.map { ($0.id, $0.code) }) { first, _ in first })
        } catch {
            guard mine == turn, !stopped else { return .later }
            switch error as? ServerError {
            case .refused(409, "scans_deleted"):
                // On another device. What was scanned until now is never sent, also when the new number can't be had right away.
                state.begin(nil)
                save()
                mark()
                await meet()
                return .later
            case .refused(403, "scans_off"):
                (state.takes, state.looked) = (false, now())
                save()
                return .later
            // Only from the server itself, and not from something in front of it.
            case .refused(400, .some): return .never
            case .refused(413, _): return .tooLarge
            default: return .later
            }
        }
    }

    private func scans(of pile: ScanResultsState.Pile) async -> [SavedScan] {
        guard let log else { return [] }
        return await Task.detached(priority: .utility) {
            log.flush()
            guard let data = try? Data(contentsOf: log.file, options: .mappedIfSafe) else { return [] }
            return SavedScan.read(data, pile: pile.id.uuidString)
        }.value
    }

    // MARK: Testing the scanner

    /// Asks this version of the scanner about the saved pictures of scans that the server has and whose right card is known, once for each, and sends
    /// what it answers. The pictures stay here. It can be stopped between any two, and goes on from there the next time.
    /// - Parameters:
    ///   - data: what the scanner compares with now, as it is in the log. Nil: it isn't ready.
    ///   - goOn: whether this still is a good moment. Asked before each picture.
    ///   - answer: `ScanPipeline.replay`.
    func replay(with data: String?, while goOn: () -> Bool, _ answer: (URL) async -> ScanLogLine?) async {
        let mine = turn
        guard maySend(mine), goOn(), !replaying, let log, let data, let pile = state.pile else { return }
        replaying = true
        defer { replaying = false }
        let scans = await scans(of: pile), saved = await log.savedFrames()
        guard maySend(mine) else { return }
        let version = "\(log.source.app) \(data)"
        if state.replays?.version != version { state.replays = .init(version: version) }
        let left = scans.filter {
            $0.right != nil && (state.taken[$0.frame] ?? 0) > 0 && saved.contains($0.frame) && !state.replays!.frames.contains($0.frame)
        }
        var done: [(frame: String, replay: SentReplay)] = []
        var failed = 0
        for scan in left {
            guard maySend(mine), goOn(), failed < Self.failures else { break }
            guard let line = await answer(log.frame(scan.frame)), let sent = SentAnswer(line) else {
                failed += 1
                continue
            }
            // It has got other cards on the way. All are asked again another time.
            guard line.data == data else { break }
            failed = 0
            done.append((scan.frame, SentReplay(scan: pile.id(of: scan.frame), answer: sent)))
            if done.count == Self.batch {
                guard await send(done, pile, mine) else { return }
                done = []
            }
        }
        // Also when it was stopped: these have been worked out.
        if !done.isEmpty { _ = await send(done, pile, mine) }
    }

    private func send(_ done: [(frame: String, replay: SentReplay)], _ pile: ScanResultsState.Pile, _ mine: Int) async -> Bool {
        guard maySend(mine), let server else { return false }
        switch await outcome(mine, { try await server.send(done.map(\.replay), to: pile.collection) }) {
        case .taken(let refused):
            // The server has deleted that scan because of its age.
            for (frame, replay) in done where refused[replay.scan] == "unknown_scan" { (state.refused[frame], state.taken[frame]) = (state.taken[frame], nil) }
        case .never, .tooLarge: break
        case .later: return false
        }
        state.replays?.frames.formUnion(done.map(\.frame))
        save()
        return true
    }
}
