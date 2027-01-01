import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os
@testable import KortopiaKit

func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "KortopiaKitTests-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// For what happens in a task of its own, such as ending the session after signing out.
func until(_ done: () -> Bool) async throws {
    for _ in 0..<1000 where !done() { try await Task.sleep(for: .milliseconds(2)) }
    #expect(done())
}

func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!)
}

func card(_ ref: String = "sv01-001", language: String = "en") -> SavedCard {
    SavedCard(id: "\(language)/\(ref)", name: "Pineco", number: "001/198", setID: "sv01", setName: "Scarlet & Violet", versions: ["normal", "reverse"])
}

let picture: Data = {
    let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}()

/// A server as the contract describes it, in memory: users, their keys and portfolios, cards and prices. It can lose answers, refuse and start over.
final class PretendServer: Sendable {
    struct Copy {
        var card: SavedCard, version: String, condition: String, addedAt: Int64, removed: Bool, rev: Int
        /// "company", "grade" and perhaps "number". Nil: it isn't graded.
        var grading: [String: String]?
    }
    struct Value: Sendable {
        var day: String, value: Int
        var fromPrices: Int?
        var source = "cardmarket", currency = "EUR"
        /// What counted with a price for its grade. Only sent when it is asked for, and then also when nothing did.
        var graded: [PortfolioDay.Graded] = []
    }
    /// A price for a company and a grade. Without an amount it was taken away.
    struct Slab: Sendable {
        var card = "en/sv01-001", version = "normal", company = "moss", grade = "9", source = "slabsales", currency = "USD", day = "2030-06-15"
        var market: Int?, low: Int?
        var key: String { [card, version, company, grade, source, currency].joined(separator: "|") }
    }
    struct User { var copies: [String: Copy] = [:], seen: Set<String> = [], rev = 0 }
    struct State {
        var users: [String: User] = [:]
        /// Key -> user.
        var keys: [String: String] = [:]
        /// Raised when the server is put back to an earlier time: all cursors from before are refused.
        var epoch = 1
        /// The rows of each feed, with the number of the change they came with. Nil: removed.
        var cards: [(id: String, name: String?, rev: Int)] = []
        var prices: [(id: String, market: Int?, rev: Int)] = []
        /// An empty list: the card has none any more.
        var fingerprints: [(id: String, prints: [Data], rev: Int)] = []
        /// The server has no fingerprints by the app's method.
        var noFingerprints = false
        /// The changes asked for, with their query.
        var asked: [String] = []
        /// The value of each day, by user. A day is never removed: only a server that was put back lacks some.
        var days: [String: [(id: String, value: Value, rev: Int)]] = [:]
        var pageSize = 1000
        var requests: [(method: String, path: String, user: String?, body: Data?)] = []
        /// What to do with the next requests to a path that ends like this, before they are answered as usual.
        var trouble: [Trouble] = []
        var refusedVersions: Set<String> = []
        /// What each condition is worth. Nil: a server from before there was any.
        var shares: [String: Int]?
        /// The companies that grade cards. Nil: a server from before there were gradings. It may still have some, from when it knew them.
        var gradingCompanies: [[String: Any]]?
        /// The answer with the exchange rates and its tag. Nil: the server has none.
        var rates: (body: String, tag: String)?
        /// The tag each time the rates were asked for. They aren't among `requests`, nor is `trouble` theirs: they are asked for beside the rest.
        var ratesTags: [String?] = []
        /// What happens to every request for the rates.
        var ratesTrouble: Trouble?
        /// Where each user's profile picture is, by user. None: left out, as also a server from before there were any does.
        var pictures: [String: String] = [:]
        /// The prices for graded cards, with when they came by `clock`. Nil: a server from before there were any.
        var gradedPrices: [(slab: Slab, stamp: Int)]?
        /// The cursor each time they were asked for, also of a server that has none. Such a server's question isn't among `requests`, as with the rates.
        var gradedAsked: [String?] = []
        var clock = 0
        /// When a copy was last added or changed, by `clock`, found out when the prices are asked for: by user and copy.
        var entered: [String: (rev: Int, stamp: Int)] = [:]
        /// Whether each request for the days asked for the graded ones.
        var valuesGraded: [Bool] = []
        /// The rates of earlier days. Empty: the server has none.
        var history: [(day: String, rates: [String: Double])] = []
        /// `from` each time they were asked for. Beside the rest, as `ratesTags`.
        var historyAsked: [String?] = []
        var historyTrouble: Trouble?
        var newKeys = 0
        var busy = 0, mostAtOnce = 0
    }
    enum Trouble {
        case noAnswer, loseAnswer, cutOff, status(Int, String?), answer(Int, String), slow(Duration)
        /// The answer comes 90 seconds later, or at once with CancellationError when the request is cancelled, as a request to a
        /// real server does. The tests that use it have a one-minute time limit, which always comes first: with a broken app the
        /// test fails with its name, and the run ends by itself when the 90 seconds are over.
        case held
        case meanwhile(@Sendable () async throws -> Void)
    }

    /// Two companies that don't exist.
    static var companies: [[String: Any]] {
        [company("moss", "Moss", "^[0-9]{5,10}$", "00000000", ["10", "9", "8.5"]), company("cove", "Cove", "^[A-Z0-9]{6,12}$", "A0000000", ["pristine-10", "10", "9"])]
    }

    private static func company(_ code: String, _ name: String, _ pattern: String, _ example: String, _ grades: [String]) -> [String: Any] {
        ["code": code, "name": name, "numberPattern": pattern, "numberExample": example, "grades": grades.map { ["code": $0, "name": $0] }]
    }

    /// From now on it takes gradings, or does again.
    func takeGradings(_ companies: [[String: Any]] = PretendServer.companies) {
        state.withLockUnchecked { $0.gradingCompanies = companies }
    }

    /// New or other prices for graded cards. The first one makes it a server that has them.
    func price(_ slabs: Slab...) {
        change { state in
            state.clock += 1
            for slab in slabs {
                var all = state.gradedPrices ?? []
                all.removeAll { $0.slab.key == slab.key }
                state.gradedPrices = all + [(slab, state.clock)]
            }
        }
    }

    /// From now on it has prices for graded cards, none to begin with.
    func takeGradedPrices() { change { $0.gradedPrices = $0.gradedPrices ?? [] } }

    /// What a change says about the grading, checked as the server does it. Nil: refused. `.some(nil)`: it isn't graded any more.
    private static func grading(_ sent: Any, _ companies: [[String: Any]]) -> [String: String]?? {
        guard let sent = sent as? [String: String], let code = sent["company"] else { return nil }
        if code.isEmpty { return sent.count == 1 ? .some(nil) : nil }
        guard let company = companies.first(where: { $0["code"] as? String == code }), let grade = sent["grade"],
              (company["grades"] as! [[String: String]]).contains(where: { $0["code"] == grade }),
              Set(sent.keys).isSubset(of: ["company", "grade", "number"])
        else { return nil }
        if let number = sent["number"], number.range(of: company["numberPattern"] as! String, options: .regularExpression) != number.startIndex..<number.endIndex {
            return nil
        }
        return .some(sent)
    }

    let state = OSAllocatedUnfairLock(uncheckedState: State())
    let address = ServerAddress("cards.example.org")!

    func change<T>(_ body: (inout State) throws -> T) rethrows -> T { try state.withLockUnchecked(body) }
    var paths: [String] { change { $0.requests.map(\.path) } }
    var asked: [String] { change { $0.asked } }
    func copies(_ user: String) -> [String: Copy] { change { ($0.users[user]?.copies ?? [:]).filter { !$0.value.removed } } }

    /// As another device would do it.
    func edit(_ user: String, _ body: (inout Copy) -> Void, copy: String) {
        change { state in
            state.users[user]!.rev += 1
            body(&state.users[user]!.copies[copy]!)
            state.users[user]!.copies[copy]!.rev = state.users[user]!.rev
        }
    }

    func add(_ user: String, _ card: SavedCard, version: String = "normal", copy: String = UUID().uuidString.lowercased(), at: Int64 = 1000) -> String {
        change { state in
            state.users[user, default: User()].rev += 1
            state.users[user]!.copies[copy] = Copy(card: card, version: version, condition: "", addedAt: at, removed: false, rev: state.users[user]!.rev)
        }
        return copy
    }

    func deliver(cards: [String: String?] = [:], prices: [String: Int?] = [:]) {
        change { state in
            let rev = (state.cards.map(\.rev) + state.prices.map(\.rev)).max() ?? 0
            for (id, name) in cards { state.cards.removeAll { $0.id == id }; state.cards.append((id, name, rev + 1)) }
            for (id, market) in prices { state.prices.removeAll { $0.id == id }; state.prices.append((id, market, rev + 1)) }
        }
    }

    func deliver(fingerprints: [String: [Data]]) {
        change { state in
            let rev = state.fingerprints.map(\.rev).max() ?? 0
            for (id, prints) in fingerprints { state.fingerprints.removeAll { $0.id == id }; state.fingerprints.append((id, prints, rev + 1)) }
        }
    }

    /// New or changed days of a user's portfolio.
    func work(_ user: String, _ days: [Value]) {
        change { state in
            let rev = (state.days[user]?.map(\.rev).max() ?? 0) + 1
            for value in days {
                let id = "\(value.source) \(value.currency) \(value.day)"
                state.days[user, default: []].removeAll { $0.id == id }
                state.days[user, default: []].append((id, value, rev))
            }
        }
    }

    /// Other rates, or another day's, from now on.
    func quote(_ rates: [String: Double], day: String = "2030-06-14") {
        let answer: [String: Any] = ["day": day, "base": "EUR", "source": "ecb", "rates": rates.merging(["EUR": 1]) { a, _ in a }]
        let body = String(decoding: try! JSONSerialization.data(withJSONObject: answer, options: .sortedKeys), as: UTF8.self)
        change { $0.rates = (body, "\"\(body.hashValue)\"") }
    }

    var transport: Transport {
        { request in
            let path = String(request.url!.path(percentEncoded: true).dropFirst("/api/v1".count))
            let key = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
            // Not among `requests`: the rates, and the prices for graded cards of a server that has none.
            let beside = path == "/rates" || path == "/rates/history"
                || path == "/portfolio/graded-prices" && self.change { $0.gradedPrices == nil }
            let trouble: Trouble? = self.change { state in
                if path == "/rates" { return state.ratesTrouble }
                if path == "/rates/history" { return state.historyTrouble }
                if beside { return nil }
                state.busy += 1
                state.mostAtOnce = max(state.mostAtOnce, state.busy)
                state.requests.append((request.httpMethod!, path, key.flatMap { state.keys[$0] }, request.httpBody))
                if path.hasPrefix("/changes/") {
                    let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
                    state.asked.append("\(path.dropFirst("/changes/".count)) \(query.filter { $0.name == "language" }.compactMap(\.value).joined(separator: ","))")
                }
                return state.trouble.isEmpty ? nil : state.trouble.removeFirst()
            }
            defer { if !beside { self.change { $0.busy -= 1 } } }
            switch trouble {
            case .answer(let status, let body):
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            case .noAnswer: throw URLError(.notConnectedToInternet)
            case .status(let status, let code): return self.problem(request, status, code)
            case .slow(let time): try await Task.sleep(for: time)
            default: break
            }
            let answer = try self.answer(request, path, key)
            switch trouble {
            case .loseAnswer: throw URLError(.networkConnectionLost)
            case .cutOff: return (answer.0.prefix(answer.0.count / 2), answer.1)
            case .held: try await Task.sleep(for: .seconds(90))
            case .meanwhile(let work): try await work()
            default: break
            }
            return answer
        }
    }

    private func reply(_ request: URLRequest, _ status: Int, _ body: Any) -> (Data, URLResponse) {
        (try! JSONSerialization.data(withJSONObject: body), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func problem(_ request: URLRequest, _ status: Int, _ code: String?) -> (Data, URLResponse) {
        guard let code else { return (Data("<html>".utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) }
        return reply(request, status, ["status": status, "code": code, "detail": "For people"])
    }

    private func answer(_ request: URLRequest, _ path: String, _ key: String?) throws -> (Data, URLResponse) {
        guard let user = change({ state in key.flatMap { state.keys[$0] } }) else { return problem(request, 401, "not_signed_in") }
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch path {
        case "/portfolio/sync": return try portfolio(request, user)
        case "/portfolio/values":
            // A server from before there were graded ones pays no attention to the word. A cursor is only good for the same answer.
            let graded = change { state in
                let graded = query.contains { $0.name == "graded" && $0.value == "true" }
                state.valuesGraded.append(graded)
                return graded && state.gradedPrices != nil
            }
            return feed(request, query, kind: graded ? "g|" : "", rows: change { ($0.days[user] ?? []).map { ($0.rev, $0.id, $0.value as Any) } }) { page in
                ["days": page.map { row in
                    let value = row.2 as! Value
                    let parts = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(value.graded))
                    return ["day": value.day, "source": value.source, "currency": value.currency, "value": value.value, "copies": 3, "unpriced": 1, "olderPrice": 0]
                        .merging(value.fromPrices.map { ["fromPrices": $0, "fromCards": 500] } ?? [:]) { $1 }
                        .merging(graded ? ["graded": parts] : [:]) { $1 }
                }]
            }
        case "/portfolio/graded-prices":
            return gradedPrices(request, query, user)
        case "/rates/history":
            let from = query.first { $0.name == "from" }?.value
            let history = change { state in
                state.historyAsked.append(from)
                return state.history
            }
            if history.isEmpty { return problem(request, 404, "no_rates") }
            let days = history.filter { $0.day >= from ?? "" }.sorted { $0.day < $1.day }
                .map { ["day": $0.day, "rates": $0.rates.merging(["EUR": 1]) { a, _ in a }] as [String: Any] }
            return reply(request, 200, ["base": "EUR", "source": "ecb", "days": days])
        case "/rates":
            let tag = request.value(forHTTPHeaderField: "If-None-Match")
            guard let rates = change({ state in
                state.ratesTags.append(tag)
                return state.rates
            }) else { return problem(request, 404, "no_rates") }
            let known = tag == rates.tag
            return (Data(known ? "".utf8 : rates.body.utf8),
                    HTTPURLResponse(url: request.url!, statusCode: known ? 304 : 200, httpVersion: nil, headerFields: ["ETag": rates.tag])!)
        case "/changes/cards":
            return feed(request, query, rows: change { $0.cards.map { ($0.rev, $0.id, $0.name.map { $0 as Any }) } }) { page in
                ["sets": Set(page.map { $0.1.prefix { $0 != "/" } }).map {
                    ["id": "\($0)/sv01", "language": "\($0)", "name": "Scarlet & Violet", "releaseDate": "2023-03-31", "official": 198] },
                 "cards": page.compactMap { _, id, name in name.map { ["id": id, "set": "\(id.prefix { $0 != "/" })/sv01", "name": $0, "number": "001", "versions": ["normal"], "reprinted": false,
                                                                      "stamped": false, "images": ["small": "v1", "large": "v1"], "new-field": 1] as [String: Any] } },
                 "removedSets": [], "removedCards": page.filter { $0.2 == nil }.map(\.1)]
            }
        case "/changes/prices":
            return feed(request, query, rows: change { $0.prices.map { ($0.rev, $0.id, $0.market.map { $0 as Any }) } }) { page in
                ["sources": [["source": "cardmarket", "currency": "EUR", "day": "2026-12-28"]],
                 "prices": page.map { _, id, market in
                     ["card": id, "version": "normal", "source": "cardmarket", "currency": "EUR", "day": "2026-12-28"].merging(market.map { ["market": $0] } ?? [:]) { $1 } }]
            }
        case "/changes/fingerprints":
            if change({ $0.noFingerprints }) { return problem(request, 404, "not_found") }
            return feed(request, query, rows: change { $0.fingerprints.map { ($0.rev, $0.id, $0.prints as Any) } }) { page in
                ["cards": page.map { _, id, prints in ["card": id, "fingerprints": (prints as! [Data]).map { $0.base64EncodedString() }] as [String: Any] }]
            }
        case "/auth/renew":
            return change { state in
                state.newKeys += 1
                let new = "renewed-\(state.newKeys)"
                state.keys[new] = user // the old one works until this one is used; the tests end it themselves
                return reply(request, 200, ["key": new, "expiresAt": 1, "user": ["id": user, "username": user, "administrator": false]])
            }
        case "/me":
            var me: [String: Any] = ["id": user, "username": user, "administrator": false, "hasPassword": false,
                                     "identities": [["id": "1", "provider": "main"]]]
            me["picture"] = change { $0.pictures[user] }
            return reply(request, 200, me)
        case "/auth/sign-out":
            change { state in state.keys[key!] = nil }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!)
        default:
            if path.hasPrefix("/images/") { return (picture, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!) }
            return problem(request, 404, "not_found")
        }
    }

    /// Of the cards in the user's portfolio, and all of a card's again when a copy of it was added, brought back or changed.
    private func gradedPrices(_ request: URLRequest, _ query: [URLQueryItem], _ user: String) -> (Data, URLResponse) {
        let rows: [(Int, String, Any?)]? = change { state in
            state.gradedAsked.append(query.first { $0.name == "cursor" }?.value)
            guard let prices = state.gradedPrices else { return nil }
            var cards: [String: Int] = [:]
            for (id, copy) in state.users[user]?.copies ?? [:] where !copy.removed {
                let key = "\(user)/\(id)"
                if state.entered[key]?.rev != copy.rev {
                    state.clock += 1
                    state.entered[key] = (copy.rev, state.clock)
                }
                cards[copy.card.id] = max(cards[copy.card.id] ?? 0, state.entered[key]!.stamp)
            }
            return prices.compactMap { slab, stamp in
                cards[slab.card].map { (max(stamp, $0), slab.key, slab.market ?? slab.low != nil ? slab as Any : nil) }
            }
        }
        guard let rows else { return problem(request, 404, "not_found") }
        return feed(request, query, rows: rows) { page in
            ["prices": page.map { _, key, row in
                let parts = key.split(separator: "|").map(String.init), slab = row as? Slab
                var price: [String: Any] = ["card": parts[0], "version": parts[1], "company": parts[2], "grade": parts[3], "source": parts[4],
                                            "currency": parts[5], "day": slab?.day ?? "2030-06-20"]
                price["market"] = slab?.market
                price["low"] = slab?.low
                return price
            }]
        }
    }

    /// "<epoch>.<rev>.<id>": after that row.
    private func position(_ cursor: String?, epoch: Int) -> (rev: Int, id: String)?? {
        guard let cursor else { return .some(nil) }
        let parts = cursor.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
        return Int(parts[0]) == epoch ? .some((Int(parts[1])!, String(parts[2]))) : nil
    }

    private func feed(_ request: URLRequest, _ query: [URLQueryItem], kind: String = "", rows: [(Int, String, Any?)],
                      _ body: ([(Int, String, Any?)]) -> [String: Any]) -> (Data, URLResponse) {
        let (epoch, size) = change { ($0.epoch, $0.pageSize) }
        // A cursor is only good for the same languages.
        let languages = query.filter { $0.name == "language" }.compactMap(\.value)
        let prefix = kind + (languages.isEmpty ? "" : languages.joined(separator: "+") + "|")
        let cursor = query.first { $0.name == "cursor" }?.value
        if let cursor, !cursor.hasPrefix(prefix) { return problem(request, 410, "cursor_expired") }
        guard let after = position(cursor.map { String($0.dropFirst(prefix.count)) }, epoch: epoch) else { return problem(request, 410, "cursor_expired") }
        let rows = languages.isEmpty ? rows : rows.filter { row in languages.contains { row.1.hasPrefix("\($0)/") } }
        let left = rows.filter { row in after.map { (row.0, row.1) > ($0.rev, $0.id) } ?? (row.2 != nil) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        let page = Array(left.prefix(size)), more = left.count > size
        let last = more ? (page.last!.0, page.last!.1) : (rows.map(\.0).max() ?? 0, "~")
        return reply(request, 200, body(page).merging(["cursor": "\(prefix)\(epoch).\(last.0).\(last.1)", "more": more]) { $1 })
    }

    /// The same rules as the server's `Portfolio.kt`.
    private func portfolio(_ request: URLRequest, _ user: String) throws -> (Data, URLResponse) {
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let cursor = body["cursor"] as? String
        return change { state in
            // A field that it doesn't know makes it refuse all of the request.
            if state.gradingCompanies == nil, (body["changes"] as! [[String: Any]]).contains(where: { $0["grading"] != nil }) {
                return problem(request, 400, "bad_request")
            }
            guard let after = position(cursor, epoch: state.epoch) else { return problem(request, 410, "cursor_expired") }
            var mine = state.users[user] ?? User()
            var refused: [[String: String]] = [], stillRemoved: [String] = []
            let before = mine.copies, rev = mine.rev + 1
            for change in body["changes"] as! [[String: Any]] {
                let id = change["id"] as! String, copy = change["copy"] as! String, type = change["type"] as! String
                if mine.seen.contains(id) { continue }
                func refuse(_ code: String) { refused.append(["id": id, "code": code, "detail": ""]) }
                if let version = change["version"] as? String, state.refusedVersions.contains(version) { refuse("invalid"); continue }
                var grading: [String: String]??
                if let sent = change["grading"], !(sent is NSNull) {
                    grading = Self.grading(sent, state.gradingCompanies!)
                    if grading == nil { refuse("invalid"); continue }
                }
                if type == "add" {
                    if let there = mine.copies[copy] {
                        if there.removed { stillRemoved.append(copy) }
                    } else {
                        let card = try! JSONDecoder().decode(SavedCard.self, from: JSONSerialization.data(withJSONObject: change["card"]!))
                        mine.copies[copy] = Copy(card: card, version: change["version"] as! String, condition: change["condition"] as? String ?? "",
                                                 addedAt: (change["at"] as! NSNumber).int64Value, removed: false, rev: rev,
                                                 grading: grading ?? nil)
                    }
                } else {
                    guard mine.copies[copy] != nil else { refuse("unknown_copy"); continue }
                    if type == "remove" { mine.copies[copy]!.removed = true }
                    if type == "restore" { mine.copies[copy]!.removed = false }
                    if type == "change" {
                        if let version = change["version"] as? String { mine.copies[copy]!.version = version }
                        if let condition = change["condition"] as? String { mine.copies[copy]!.condition = condition }
                        if let grading { mine.copies[copy]!.grading = grading }
                    }
                }
                mine.seen.insert(id)
            }
            // Those that a later change restored are there.
            stillRemoved = stillRemoved.filter { mine.copies[$0]!.removed }
            // What ends as it began isn't sent to anybody.
            for (id, copy) in mine.copies {
                let old = before[id]
                if old == nil || old!.version != copy.version || old!.condition != copy.condition || old!.grading != copy.grading
                    || old!.removed != copy.removed {
                    mine.copies[id]!.rev = rev
                    mine.rev = rev
                }
            }
            state.users[user] = mine
            let size = min(state.pageSize, body["limit"] as? Int ?? 2000)
            let left = mine.copies.filter { id, copy in after.map { (copy.rev, id) > ($0.rev, $0.id) } ?? !copy.removed }.sorted { ($0.value.rev, $0.key) < ($1.value.rev, $1.key) }
            let page = left.prefix(size), more = left.count > size
            let next = more ? "\(state.epoch).\(page.last!.value.rev).\(page.last!.key)" : "\(state.epoch).\(mine.rev).~"
            let graded = state.gradingCompanies != nil
            let copies: [[String: Any]] = page.filter { !$0.value.removed }.map { id, copy in
                ["id": id, "version": copy.version, "condition": copy.condition, "addedAt": copy.addedAt,
                 "card": try! JSONSerialization.jsonObject(with: JSONEncoder().encode(copy.card))]
                    .merging((graded ? copy.grading : nil).map { ["grading": $0 as Any] } ?? [:]) { $1 }
            }
            var answer: [String: Any] = ["cursor": next, "more": more, "refused": refused, "copies": copies,
                                         "removed": page.filter(\.value.removed).map(\.key) + stillRemoved]
            if let shares = state.shares { answer["conditionShares"] = shares }
            if let companies = state.gradingCompanies { answer["gradingCompanies"] = companies }
            return reply(request, 200, answer)
        }
    }
}

/// One phone with one user signed in.
final class Phone: Sendable {
    let server: PretendServer
    let store: AccountStore
    let keys = KeysInMemory()
    let folder = temporaryDirectory()
    let connection: ServerConnection
    let portfolio: PortfolioDatabase
    let catalog = Catalog.inMemory()
    let engine: SyncEngine
    let changed = OSAllocatedUnfairLock(initialState: [SyncedData]())

    init(_ server: PretendServer, user: String = "mira", key: String = UUID().uuidString) throws {
        self.server = server
        server.change { $0.keys[key] = user }
        store = AccountStore(folder: folder, keys: keys, transport: server.transport)
        let account = try store.signIn(ServerSession(key: key, user: ServerUser(id: user, username: user)), to: server.address)
        connection = store.connection(for: account)
        portfolio = try store.portfolio(of: account)
        engine = SyncEngine(server: connection, portfolio: portfolio, catalog: catalog) { [changed] data in changed.withLock { $0.append(data) } }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Copy id -> version.
    var copies: [String: String] {
        get throws { Dictionary(uniqueKeysWithValues: try portfolio.entries().flatMap { entry in entry.copies.map { ($0.id, entry.version) } }) }
    }
}
