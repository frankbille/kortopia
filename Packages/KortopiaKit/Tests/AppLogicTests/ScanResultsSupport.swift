import CardScanner
import CoreImage
import CryptoKit
import Foundation
import KortopiaKit
import Synchronization
import Testing
@testable import AppLogic
@testable import KortopiaKit

/// The contract of "What came of scans", held to strictly. The forms are copied from the server's openapi.yaml, not taken from the app.
nonisolated enum Contract {
    static let app = #"^[0-9]{1,5}(\.[0-9]{1,5}){0,3}( \([0-9]{1,10}(\.[0-9]{1,5}){0,2}\))?$"#
    static let system = #"^[0-9]{1,4}(\.[0-9]{1,4}){0,3}$"#
    static let device = #"^[A-Za-z]{1,20}[0-9]{1,3}(,[0-9]{1,3}|_[0-9]{1,3})?$"#
    static let data = #"^[a-z0-9]+(-[a-z0-9]+){0,5}/[0-9]{1,8}$"#
    static let rule = #"^[a-z][A-Za-z0-9]*$"#
    static let card = #"^[a-z]{2,3}(-[a-z0-9]{2,8})*/(?!\.{1,2}$)[^/;\\\s]{1,100}$"#
    static let number = #"^(([A-Z]{1,4} ?)?[0-9]{1,3}[a-z]?(/[A-Z]{0,4}[0-9]{1,3})?|[0-9]{1,3}/[A-Z]{1,3}-P)$"#
    static let uuid = #"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"#

    static let scanKeys: Set = ["id", "revision", "at", "app", "system", "device", "data", "answer", "card", "rule", "frames", "cards", "considered",
                                "numbers", "truth", "rightCard"]
    static let replayKeys: Set = ["scan", "app", "system", "data", "answer", "card", "rule", "cards", "considered", "numbers"]

    static func fits(_ value: Any?, _ pattern: String, _ most: Int) -> Bool {
        guard let text = value as? String, text.unicodeScalars.count <= most else { return false }
        let all = NSRange(location: 0, length: (text as NSString).length)
        return (try! NSRegularExpression(pattern: pattern)).firstMatch(in: text, range: all)?.range == all
    }

    static func whole(_ value: Any?, _ range: ClosedRange<Int64>) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue == number.doubleValue.rounded() else {
            return false
        }
        return range.contains(number.int64Value)
    }

    /// What is wrong with what the scanner answered, in a scan or a replay.
    static func answer(_ sent: [String: Any]) -> String? {
        if !fits(sent["app"], app, 40) || !fits(sent["system"], system, 20) || !fits(sent["data"], data, 50) { return "version" }
        guard let answer = sent["answer"] as? String, ["card", "asked", "gave-up"].contains(answer) else { return "answer" }
        if (sent["card"] != nil) != (answer == "card") || (sent["rule"] != nil) != (answer == "card") { return "card only with card" }
        if (sent["cards"] != nil) != (answer == "asked") { return "cards only with asked" }
        if answer == "card", !fits(sent["card"], card, 120) || !fits(sent["rule"], rule, 30) { return "card or rule" }
        if answer == "asked" {
            guard let cards = sent["cards"] as? [Any], (1...12).contains(cards.count), cards.allSatisfy({ fits($0, card, 120) }) else { return "cards" }
        }
        if let value = sent["considered"] {
            guard let considered = value as? [[String: Any]], considered.count <= 12 else { return "considered" }
            for one in considered {
                guard Set(one.keys) == ["card", "similarity"], fits(one["card"], card, 120), let alike = one["similarity"] as? NSNumber,
                      (-1.01...1.01).contains(alike.doubleValue) else { return "considered" }
            }
            if Set(considered.compactMap { $0["card"] as? String }).count != considered.count { return "considered twice" }
        }
        if let value = sent["numbers"] {
            guard let numbers = value as? [Any], numbers.count <= 12, numbers.allSatisfy({ fits($0, number, 12) }) else { return "numbers" }
        }
        return nil
    }

    static func scan(_ sent: [String: Any]) -> String? {
        if !Set(sent.keys).isSubset(of: scanKeys) { return "unknown key" }
        if !fits(sent["id"], uuid, 36) || !whole(sent["revision"], 1...1_000_000) || !whole(sent["at"], 1...Int64.max) { return "id, revision or at" }
        if !fits(sent["device"], device, 30) { return "device" }
        if sent["frames"] != nil, !whole(sent["frames"], 1...1_000_000) { return "frames" }
        guard let truth = sent["truth"] as? String, ["unknown", "confirmed", "corrected", "wrong"].contains(truth) else { return "truth" }
        if (sent["rightCard"] != nil) != (truth == "confirmed" || truth == "corrected") { return "rightCard" }
        if sent["rightCard"] != nil, !fits(sent["rightCard"], card, 120) { return "rightCard" }
        return answer(sent)
    }

    static func replay(_ sent: [String: Any]) -> String? {
        if !Set(sent.keys).isSubset(of: replayKeys) { return "unknown key" }
        if !fits(sent["scan"], uuid, 36) { return "scan" }
        return answer(sent)
    }
}

/// A server that keeps what it is sent, for several users by their key, and can be made to fail.
nonisolated final class ScanServer: Sendable {
    struct Request: Sendable {
        let method, path: String
        let headers: [String: String]
        let body: Data?
        let user: String?
    }

    enum Trouble: Sendable {
        /// Done, but the answer never arrives.
        case lost
        case noAnswer
        case status(Int, String?)
    }

    struct Stored: Sendable {
        var revision: Int
        var truth: String
        var rightCard: String?
        /// As it came the first time.
        let first: Data
        var sent = 1
    }

    struct User: Sendable {
        var collection: Int64 = 1
        var scans: [String: Stored] = [:]
        /// By scan, app and data.
        var replays: [String: Data] = [:]
    }

    struct State: Sendable {
        /// What `GET /server` says. Nil: an older server, which doesn't say.
        var receiving: Bool? = true
        var keptDays = 365
        var users: [String: User] = [:]
        var requests: [Request] = []
        var unknownCards: Set<String> = []
        /// The largest body that is taken.
        var most = 256 * 1024
        var troubles: [(route: String, trouble: Trouble)] = []
        /// Routes such as "POST /me/scans" whose answers wait.
        var held: Set<String> = []
        var waiting = 0
        var running = 0, mostRunning = 0
        /// What the server found against the contract. Nothing, when the app is right.
        var faults: [String] = []
    }

    private let state = Mutex(State())

    func change<T: Sendable>(_ body: (inout State) -> T) -> T { state.withLock { body(&$0) } }
    var requests: [Request] { change { $0.requests } }
    var faults: [String] { change { $0.faults } }
    func user(_ name: String = "mira") -> User { change { $0.users[name] ?? User() } }
    func requests(_ route: String) -> [Request] { requests.filter { "\($0.method) \($0.path)" == route } }
    var posts: [Request] { requests("POST /me/scans") }
    var replayPosts: [Request] { requests("POST /me/scans/replays") }
    /// All requests about scans, and all that carry something.
    var private_: [Request] { requests.filter { $0.path.hasPrefix("/me/scans") || $0.body != nil } }
    /// The scans of each request, in the order they were sent.
    var sentBatches: [[[String: Any]]] { posts.map { Self.list($0.body, "scans") } }
    var sentScans: [[String: Any]] { sentBatches.flatMap(\.self) }
    var sentReplays: [[String: Any]] { replayPosts.flatMap { Self.list($0.body, "replays") } }

    static func list(_ body: Data?, _ name: String) -> [[String: Any]] {
        ((try? JSONSerialization.jsonObject(with: body ?? Data())) as? [String: Any])?[name] as? [[String: Any]] ?? []
    }

    func trouble(_ route: String, _ trouble: Trouble, times: Int = 1) { change { $0.troubles += Array(repeating: (route, trouble), count: times) } }
    func hold(_ route: String) { _ = change { $0.held.insert(route) } }
    func release() { change { $0.held = [] } }
    /// As another device would.
    func deleteElsewhere(_ name: String = "mira") {
        change { state in
            let next = (state.users[name]?.collection ?? 1) + 1
            state.users[name] = User(collection: next)
        }
    }

    var transport: Transport {
        { request in try await self.answer(request) }
    }

    /// Doesn't care that the task was cancelled, so that an answer can come late.
    private static func pause() async {
        await withCheckedContinuation { done in DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(1)) { done.resume() } }
    }

    private func answer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let path = String(request.url!.path.dropFirst("/api/v1".count)), route = "\(request.httpMethod!) \(path)"
        let user = request.value(forHTTPHeaderField: "Authorization").map { String($0.dropFirst("Bearer key-".count)) }
        change { state in
            state.requests.append(Request(method: request.httpMethod!, path: path, headers: request.allHTTPHeaderFields ?? [:], body: request.httpBody,
                                          user: user))
            if path.hasPrefix("/me/scans") {
                state.running += 1
                state.mostRunning = max(state.mostRunning, state.running)
            }
            if state.held.contains(route) { state.waiting += 1 }
        }
        defer { if path.hasPrefix("/me/scans") { change { $0.running -= 1 } } }
        await Self.pause()
        for _ in 0..<5000 where change({ $0.held.contains(route) }) { await Self.pause() }
        let trouble: Trouble? = change { state in
            guard let index = state.troubles.firstIndex(where: { $0.route == route }) else { return nil }
            return state.troubles.remove(at: index).trouble
        }
        switch trouble {
        case .noAnswer: throw URLError(.notConnectedToInternet)
        case .status(let status, let code): return reply(request, status, code.map { ["code": $0] } ?? ["message": "a proxy"])
        case .lost:
            _ = change { Self.handle(&$0, route, user, request.httpBody) }
            throw URLError(.networkConnectionLost)
        case nil:
            let (status, body): (Int, Data) = change { Self.handle(&$0, route, user, request.httpBody) }
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func reply(_ request: URLRequest, _ status: Int, _ body: [String: String]) -> (Data, URLResponse) {
        (try! JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private static func json(_ status: Int, _ body: Any) -> (Int, Data) { (status, try! JSONSerialization.data(withJSONObject: body)) }
    private static func problem(_ status: Int, _ code: String) -> (Int, Data) { json(status, ["code": code]) }

    private static func handle(_ state: inout State, _ route: String, _ name: String?, _ body: Data?) -> (Int, Data) {
        if route == "GET /server" {
            var info: [String: Any] = ["apiVersion": 1, "version": "test", "signUp": false, "publicCatalog": false, "providers": [Any]()]
            if let receiving = state.receiving { info["scanResults"] = receiving }
            return json(200, info)
        }
        if route == "POST /auth/sign-out" { return (204, Data()) }
        guard let name else { return problem(401, "signed_out") }
        var user = state.users[name] ?? User()
        defer { state.users[name] = user }
        let receiving = state.receiving ?? false, keptDays = state.keptDays
        let collection = { (user: User) -> [String: Any] in
            ["receiving": receiving, "collection": user.collection, "scans": user.scans.count, "replays": user.replays.count,
             "keptDays": keptDays, "mostScans": 10_000]
        }
        switch route {
        case "GET /me/scans": return json(200, collection(user))
        case "DELETE /me/scans":
            user = User(collection: user.collection + 1)
            return json(200, collection(user))
        case "POST /me/scans", "POST /me/scans/replays": break
        default:
            state.faults.append("unexpected \(route)")
            return problem(404, "not_found")
        }
        let replays = route.hasSuffix("replays"), list = replays ? "replays" : "scans"
        guard let body, body.count <= state.most else { return problem(413, "too_large") }
        guard let message = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any], Set(message.keys) == ["collection", list],
              Contract.whole(message["collection"], 0...Int64.max), let sent = message[list] as? [[String: Any]], (1...100).contains(sent.count) else {
            state.faults.append("bad message")
            return problem(400, "invalid")
        }
        if state.receiving != true { return problem(403, "scans_off") }
        if (message["collection"] as! NSNumber).int64Value != user.collection { return problem(409, "scans_deleted") }
        var refused: [[String: String]] = []
        for one in sent {
            let id = one[replays ? "scan" : "id"] as? String ?? ""
            let refuse = { (code: String) in refused.append(["id": id, "code": code, "detail": ""]) }
            if let fault = replays ? Contract.replay(one) : Contract.scan(one) {
                state.faults.append("\(fault): \(one)")
                refuse("invalid")
                continue
            }
            var cards = [one["card"], one["rightCard"]].compactMap { $0 as? String } + (one["cards"] as? [String] ?? [])
            cards += (one["considered"] as? [[String: Any]] ?? []).compactMap { $0["card"] as? String }
            if !state.unknownCards.isDisjoint(with: cards) {
                refuse("unknown_card")
                continue
            }
            let raw = try! JSONSerialization.data(withJSONObject: one, options: .sortedKeys)
            if replays {
                if user.scans[id] == nil { refuse("unknown_scan") } else {
                    let key = "\(id) \(one["app"]!) \(one["data"]!)"
                    if user.replays[key] == nil { user.replays[key] = raw }
                }
                continue
            }
            let at = (one["at"] as! NSNumber).doubleValue / 1000
            if user.scans[id] == nil, Date().timeIntervalSince1970 - at > Double(state.keptDays) * 86_400 {
                refuse("too_old")
                continue
            }
            let revision = (one["revision"] as! NSNumber).intValue, truth = one["truth"] as! String, right = one["rightCard"] as? String
            if var stored = user.scans[id] {
                stored.sent += 1
                if revision > stored.revision { (stored.revision, stored.truth, stored.rightCard) = (revision, truth, right) }
                user.scans[id] = stored
            } else {
                user.scans[id] = Stored(revision: revision, truth: truth, rightCard: right, first: raw)
            }
        }
        return json(200, ["scans": user.scans.count, "replays": user.replays.count, "refused": refused])
    }
}

/// UUID version 5, worked out here so that the app's own isn't trusted.
nonisolated func version5(_ name: String, in namespace: UUID) -> String {
    var bytes = withUnsafeBytes(of: namespace.uuid) { Array($0) }
    bytes += Array(name.utf8)
    var hash = Array(Insecure.SHA1.hash(data: Data(bytes)).prefix(16))
    hash[6] = hash[6] % 16 + 0x50
    hash[8] = hash[8] % 64 + 0x80
    let hex = hash.map { String(format: "%02x", $0) }.joined()
    let at = { (from: Int, to: Int) in String(hex.dropFirst(from).prefix(to - from)) }
    return "\(at(0, 8))-\(at(8, 12))-\(at(12, 16))-\(at(16, 20))-\(at(20, 32))"
}

func eventually(_ done: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<2000 where !done() { try await Task.sleep(for: .milliseconds(2)) }
    #expect(done(), sourceLocation: sourceLocation)
}

/// Long enough for anything that was begun by itself to have reached the pretend server.
func settle() async throws { try await Task.sleep(for: .milliseconds(5)) }

private let pineco = card(), eevee = card("sv08.5-074", name: "Eevee")


/// A phone with a scan log, and one user's say about sending.
final class Collector {
    final class Clock { var time = Date() }

    let server: ScanServer
    let scans: URL
    let folder: URL
    let clock = Clock()
    let source: ScanSource
    let user: String
    var log: ScanLog
    var results: ScanResults
    let connection: ServerConnection
    /// Saves real pictures. Otherwise a small file stands for each, as making them takes long on GitHub's Macs, and everybody waits meanwhile.
    private let pictures: Bool
    private var last = Int64(Date().timeIntervalSince1970 * 1000) - 60_000

    static func temporary() -> URL { FileManager.default.temporaryDirectory.appending(path: "ScanResults-\(UUID().uuidString)") }

    static func connection(_ server: ScanServer, _ user: String) -> ServerConnection {
        let account = Account(id: "\(user)-\(UUID().uuidString)", server: ServerAddress("cards.example.org")!,
                              user: ServerUser(id: user, username: user))
        let keys = KeysInMemory()
        try! keys.save(SavedKey(key: "key-\(user)", since: Date()), for: account.id)
        return ServerConnection(account: account, keys: keys, transport: server.transport)
    }

    init(_ server: ScanServer = ScanServer(), user: String = "mira", scans: URL? = nil, folder: URL? = nil, connection: ServerConnection? = nil,
         source: ScanSource = ScanSource(app: "1.0 (12)", system: "26.5", device: "iPhone18,1"), pictures: Bool = false) {
        self.server = server
        self.user = user
        self.source = source
        self.pictures = pictures
        self.scans = scans ?? Self.temporary()
        self.folder = folder ?? Self.temporary()
        try! FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        self.connection = connection ?? Self.connection(server, user)
        log = ScanLog(directory: self.scans, source: source)
        results = ScanResults(folder: self.folder, log: log, server: self.connection) { [clock] in clock.time }
    }

    var file: URL { folder.appending(path: "results.json") }

    /// The app is closed and opened again, maybe updated.
    func restart(source: ScanSource? = nil) {
        log.flush()
        log = ScanLog(directory: scans, source: source ?? self.source)
        results = ScanResults(folder: folder, log: log, server: connection) { [clock] in clock.time }
    }

    /// Says yes, and waits for the number of the collection.
    func join() async throws {
        results.say(true)
        try await eventually { results.pile != nil }
    }

    /// A frame name is a time in milliseconds.
    func stamp() -> String {
        last += 1
        return String(last)
    }

    nonisolated static let frame = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 24, height: 32))

    static func result(_ cards: [(Card, Float)] = [(pineco, 0.83), (eevee, 0.71)], printed: [String] = ["1/198"]) -> FrameResult {
        FrameResult(candidates: cards.map { Candidate(card: $0.0, similarity: $0.1) }, printed: printed)
    }

    /// A card that the scanner answered with, saved with its frame.
    @discardableResult
    func scan(_ card: Card = pineco, result: FrameResult = Collector.result(), how: ScanTracker.Match = .artwork, stamp: String? = nil) -> String {
        let stamp = stamp ?? self.stamp()
        log.scan(card, how: how, ms: 4321.5, frames: 4, result: result, cards: 3, stamp: stamp, frame: pictures ? Self.frame : .empty())
        if !pictures {
            let file = log.frame(stamp)
            try! FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! Data("JFIF".utf8).write(to: file)
        }
        return stamp
    }

    @discardableResult
    func confirmedScan(_ card: Card = pineco) -> String {
        let stamp = scan(card)
        log.confirmed(card.id, stamp: stamp)
        return stamp
    }

    func id(_ stamp: String) -> String { version5(stamp, in: results.state.pile!.id) }
    func stored(_ id: String) -> ScanServer.Stored? { server.user(user).scans[id] }
}

extension ScanResults {
    /// The pile that scans are marked with.
    var pile: UUID? { state.pile?.id }
}
