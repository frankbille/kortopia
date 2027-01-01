import CardScanner
import CoreGraphics
import Foundation
import KortopiaKit

/// Puts the app into the state that a launch argument asks for, through the same calls as the recogniser makes.
enum DebugScreens {
    static var tab: AppTab {
        switch DebugLaunch.screen {
        case "portfolio", "set", "set-card", "set-unknown", "card", "condition-help", "portfolio-empty", "database-error",
             "settings", "currency", "sign-in-again", "first-sync", "no-answer", "grading", "grading-edit", "grading-help", "grading-code": .portfolio
        default: .scan
        }
    }

    private static let account = Account(id: "preview", server: ServerAddress("cards.example.org")!, user: ServerUser(id: "1", username: "mira"))

    /// The screens before anybody has signed in.
    static func signIn() -> SignInModel? {
        guard let screen = DebugLaunch.screen, ["address", "providers", "no-user"].contains(screen) else { return nil }
        let providers = #"{"apiVersion":1,"providers":[{"id":"home","name":"Pocket ID"},{"id":"school","name":"Skolelogin"}]}"#
        let model = SignInModel(address: screen == "address" ? "" : account.server.name, device: "", transport: { request in
            let finish = request.httpMethod == "POST"
            return (Data((finish ? #"{"code":"no_user"}"# : providers).utf8), HTTPURLResponse(url: request.url!, statusCode: finish ? 403 : 200, httpVersion: nil, headerFields: nil)!)
        }) { _, _ in }
        if screen != "address" {
            Task {
                await model.connect()
                guard screen == "no-user" else { return }
                await model.signIn(with: SignInProvider(id: "home", name: "")) { url in
                    let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
                    return URL(string: "\(SignIn.callbackScheme):/signed-in?code=1&state=\(state)")!
                }
            }
        }
        return model
    }

    static func home() -> Home {
        let screen = DebugLaunch.screen
        let catalog = (try? SampleData.catalog(sampleSets(), rates: DebugLaunch.rates != "none")) ?? .inMemory()
        let portfolio = Portfolio(catalog: catalog) {
            switch screen {
            case "portfolio-empty": try SampleData.empty()
            case "first-sync", "no-answer": try .inMemory()
            case "database-error": throw PortfolioError.damaged
            default: try SampleData.database(history: DebugLaunch.history, asian: true, invented: DebugLaunch.invented, graded: DebugLaunch.graded != "none")
            }
        }
        let folder = DebugLaunch.pictures
        let pictures = CardImageStore(folder: URL.temporaryDirectory.appending(path: "pictures-\(ProcessInfo.processInfo.processIdentifier)")) { id, _, _ in
            guard let folder else { throw ServerError.noAnswer }
            let name = id.drop { $0 != "/" }.dropFirst()
            return try Data(contentsOf: URL(filePath: folder).appending(path: "\(name).high.webp"))
        }
        let sync = SyncModel(portfolio: portfolio) { _ in
            switch screen {
            case "sign-in-again": throw ServerError.signedOut
            case "no-answer": throw ServerError.noAnswer
            case "first-sync": try await Task.sleep(for: .seconds(3600))
            default: break
            }
        }
        let known = switch screen {
        case "fetching": KnownCards(fetching: .init(share: DebugLaunch.share))
        case "fetching-no-answer": KnownCards(fetching: .init(share: DebugLaunch.share))
        case "other-language-coming", "other-language-no-answer", "unknown-set-coming", "unknown-set-no-answer", "trade-unknown-set-no-answer":
            KnownCards(coming: ["ja"])
        default: KnownCards()
        }
        if screen?.hasSuffix("no-answer") == true { known.trouble = { SyncModel.Trouble.noAnswer.text } }
        let home = Home(account: account, portfolio: portfolio, catalog: catalog, images: CardImages(catalog: catalog, store: pictures), sync: sync, known: known,
                        scans: screen == "settings" ? sampleScans() : nil, picture: UserPicture(image: DebugLaunch.avatar ? sampleAvatar() : nil),
                        results: ScanResults(sample: sampleResults()))
        prepare(portfolio: portfolio, scanner: home.scanner)
        return home
    }

    private static func sampleResults() -> ScanResultsState {
        let since = Date().addingTimeInterval(-2 * 86_400)
        return switch DebugLaunch.results {
        case "ask": ScanResultsState(since: since, takes: true)
        case "on": ScanResultsState(answer: true, since: since, takes: true, count: 128)
        case "off": ScanResultsState(answer: false, since: since, takes: true, count: 128)
        case "closed": ScanResultsState(answer: true, since: since, takes: false, count: 128)
        default: ScanResultsState()
        }
    }

    /// A hill under a sun, drawn here: a picture that nobody owns, and that can be told apart when small.
    private static func sampleAvatar() -> CGImage? {
        let side = 240
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // From the bottom up.
        context.setFillColor(red: 0.55, green: 0.8, blue: 0.98, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(red: 1, green: 0.8, blue: 0.2, alpha: 1)
        context.fillEllipse(in: CGRect(x: 132, y: 132, width: 68, height: 68))
        context.setFillColor(red: 0.2, green: 0.55, blue: 0.3, alpha: 1)
        context.fillEllipse(in: CGRect(x: -70, y: -130, width: 300, height: 260))
        context.setFillColor(red: 0.12, green: 0.42, blue: 0.24, alpha: 1)
        context.fillEllipse(in: CGRect(x: 90, y: -150, width: 260, height: 240))
        return context.makeImage()
    }

    /// As many scans as are kept, in a folder of their own that is made for the screen that shows them: never the real ones.
    private static func sampleScans() -> URL {
        let scans = URL.temporaryDirectory.appending(path: "scans-\(ProcessInfo.processInfo.processIdentifier)")
        let files = FileManager.default, frames = scans.appending(path: "frames")
        try? files.createDirectory(at: frames, withIntermediateDirectories: true)
        for number in 1...300 {
            let url = frames.appending(path: "\(number).jpg")
            guard files.createFile(atPath: url.path, contents: nil), let file = try? FileHandle(forWritingTo: url) else { continue }
            // A size without anything in it, which takes no room.
            try? file.truncate(atOffset: 400_000)
            try? file.close()
        }
        return scans
    }

    /// Whole sets for the sample cards.
    private static func sampleSets() -> [CatalogSet] {
        SampleData.sets.filter { DebugLaunch.screen != "set-unknown" || $0.id != id(DebugLaunch.set ?? "sv03.5") }
            + (DebugLaunch.screen?.contains("known-picture") == true ? SampleData.lookalikes : [])
    }

    /// The language can be left out when it is English.
    static func id(_ text: String) -> String { text.contains("/") ? text : "en/\(text)" }

    /// Also for a user who is signed in, whose portfolio is then the real one.
    static func prepare(portfolio: Portfolio, scanner: Scanner) {
        guard DebugLaunch.preview || DebugLaunch.screen != nil else { return }
        let cards = sampleCards()
        let model = scanner.model
        /// By name, or by the id after the language.
        func sample(_ name: String) -> Card? { cards.first { $0.name == name || $0.id == id(name) } }
        func found(_ name: String) {
            guard let card = sample(name) else { return }
            model.receive(ScanUpdate(event: .accept(card, how: .number), present: true, stamp: stamp()))
        }
        /// Past the pause after a tap, which a launch doesn't wait for.
        func add(_ version: String? = nil) {
            guard case .found(let result) = model.state else { return }
            portfolio.add(result.card, version: version ?? result.version, scan: result.scan)
        }
        // A card that isn't in the portfolio.
        let mew = Card(id: "en/sv03.5-151", name: "Mew ex", number: "151", setID: "sv03.5", setName: "151", official: 165,
                       printed: nil, versions: ["holo"])
        func recent() {
            guard DebugLaunch.add else {
                found("Charizard ex")
                model.receive(ScanUpdate(event: .accept(mew, how: .number), present: true))
                found("sv03.5-025")
                found("Umbreon ex")
                found("Eevee")
                return
            }
            // Two versions from one scan.
            found("svp-044")
            add("holo")
            add("holo-pokemon-center")
            // The same card twice: one added, one not.
            found("sv03.5-025")
            add()
            model.receive(ScanUpdate(event: .accept(mew, how: .number), present: true))
            add()
            add()
            found("sv03.5-025")
            found("Eevee")
            add()
        }
        let choices = cards.filter { ["Charizard ex", "Pikachu"].contains($0.name) }
        switch DebugLaunch.screen {
        case "choose":
            model.receive(ScanUpdate(event: .choose(choices), present: true))
        case "choose-preview":
            let wanted = DebugLaunch.card.flatMap(sample)
            let offered = choices + (wanted.map { choices.contains($0) ? [] : [$0] } ?? [])
            model.receive(ScanUpdate(event: .choose(offered), present: true))
            guard let shown = wanted ?? offered.first else { break }
            model.preview(shown)
            if DebugLaunch.add { model.addPreviewed(version: shown.versions.first ?? "") }
        case "found-preview":
            found(DebugLaunch.card ?? "Eevee")
            if DebugLaunch.add { model.add() }
            model.previewFound()
        case "wrong-card":
            let card = sample(DebugLaunch.card ?? "Eevee"), rest = cards.filter { $0.id != card?.id }
            guard let card else { break }
            var seen = Set<String>()
            model.receive(ScanUpdate(event: .accept(card, how: .number), present: true, stamp: stamp(), alike: Array(rest.filter { seen.insert($0.id).inserted }.prefix(6))))
            if DebugLaunch.add { model.add() }
            model.reject()
        case "choose-language":
            let cards = ["sv03.5-025", "ja/SV2a-025", "zh-tw/SV2a-006"].compactMap(sample)
            model.receive(ScanUpdate(event: .choose(cards), present: true))
            if let shown = DebugLaunch.card.flatMap(sample) { model.preview(shown) }
        case "choose-many":
            var seen = Set<String>()
            model.receive(ScanUpdate(event: .choose(Array(cards.filter { seen.insert($0.id).inserted }.prefix(12))), present: true))
        case "number-only":
            if let card = sample(DebugLaunch.card ?? "Eevee") { model.receive(ScanUpdate(event: .accept(card, how: .numberOnly), present: true)) }
        case "search", "search-chosen":
            model.searching = true
        case "picked":
            // The panel with a card chosen by hand, as the search leaves it.
            if let saved = portfolio.catalog.card(id(DebugLaunch.card ?? "Eevee")) {
                model.pickByHand(saved)
                if DebugLaunch.add { add() }
            }
        case "trade-picked":
            // Trade mode with a card chosen by hand, on the side a scan would be guessed to.
            model.setTrading(true)
            if let saved = portfolio.catalog.card(id(DebugLaunch.card ?? "moss1-012")) { model.pickByHand(saved) }
        case "search-bench": break // the bench view replaces the scanner, in RootView
        case "looking": model.receive(ScanUpdate(present: true))
        case "unknown-set", "unknown-set-coming", "unknown-set-no-answer": model.receive(ScanUpdate(present: true, unknownNumber: "12/86"))
        case "other-language", "other-language-coming", "other-language-no-answer": model.receive(ScanUpdate(present: true, foreign: .japanese))
        case "known-picture", "known-picture-preview":
            model.receive(ScanUpdate(present: true, other: true, foreign: .simplified, samePicture: lookalikes()))
            guard DebugLaunch.screen == "known-picture-preview" else { break }
            // The Traditional Chinese one, unless another is asked for.
            if let shown = lookalikes().first(where: { $0.id == id(DebugLaunch.card ?? "zh-tw/moss2-041") }) { model.lookCloser(shown) }
        case "known-picture-english":
            model.receive(ScanUpdate(present: true, other: true, foreign: .latin, samePicture: lookalikes().filter { !$0.isEnglish }))
        case "known-picture-unread": model.receive(ScanUpdate(present: true, other: true, samePicture: lookalikes()))
        case "denied": scanner.camera = .denied
        case "recent":
            recent()
            if let card = DebugLaunch.card { found(card) }
        case nil, "scan":
            found(DebugLaunch.card ?? "Eevee")
            if DebugLaunch.add { model.add() }
        case "trade", "trade-list", "trade-card", "trade-choose", "trade-removed", "trade-done", "trade-attention", "trade-finished", "trade-undo",
             "trade-changed", "trade-known-picture", "trade-unknown-set-no-answer":
            trade(portfolio: portfolio, model: model, choices: choices)
        default: break
        }
    }

    /// The cards with the same picture, as the recogniser orders them: the most alike first.
    private static func lookalikes() -> [Card] {
        let cards = SampleData.lookalikes.flatMap(\.cards).map { Card($0) }
        // The one that only looks nearly the same comes last.
        return cards.filter { $0.number == "041" } + cards.filter { $0.number != "041" }
    }

    /// Names a scan that has no saved frame, so that what is done about it can be seen in the log.
    private static func stamp() -> String { "debug-\(ScanLog.stamp())-\(Int.random(in: 100...999))" }

    /// Trade mode, with cards scanned as the recogniser would.
    private static func trade(portfolio: Portfolio, model: ScanModel, choices: [Card]) {
        let trade = model.trade
        model.setTrading(true)
        func scan(_ card: Card) { model.receive(ScanUpdate(event: .accept(card, how: .number), present: true, stamp: stamp())) }
        guard DebugLaunch.preview else {
            for id in DebugLaunch.card?.split(separator: ",") ?? [] {
                if let saved = portfolio.catalog.card(self.id(String(id))) { scan(Card(saved)) }
            }
            return
        }
        var seen = Set<String>()
        var ours = sampleCards().filter { seen.insert($0.id).inserted }
        // The most valuable on top.
        if let index = ours.firstIndex(where: { $0.name == "Umbreon ex" }) { ours.insert(ours.remove(at: index), at: 0) }
        // Those of `-card` above it.
        let wanted = (DebugLaunch.card?.split(separator: ",") ?? []).map { id(String($0)) }
        for card in wanted.reversed() {
            if let index = ours.firstIndex(where: { $0.id == card }) { ours.insert(ours.remove(at: index), at: 0) }
        }
        let theirs = SampleData.otherCards(invented: DebugLaunch.invented).map { Card($0) }
        let count = DebugLaunch.trade
        var scanned: [String: Int] = [:]
        for index in 0..<count {
            let card = ours[index % ours.count]
            scanned[card.id, default: 0] += 1
            if scanned[card.id]! > portfolio.owned(card.id).values.reduce(0, +) {
                portfolio.add(card, version: card.versions.first ?? "")
            }
        }
        for index in (0..<count).reversed() {
            scan(ours[index % ours.count])
            scan(theirs[index % theirs.count])
        }
        // In trade mode itself the first of them is also the latest.
        if DebugLaunch.screen == "trade", !wanted.isEmpty { scan(ours[0]) }
        switch DebugLaunch.screen {
        case "trade-known-picture": model.receive(ScanUpdate(present: true, other: true, foreign: .simplified, samePicture: lookalikes()))
        case "trade-unknown-set-no-answer": model.receive(ScanUpdate(present: true, other: true, unknownNumber: "12/86"))
        case "trade-list": trade.list = DebugLaunch.card == nil ? .theirs : .ours
        case "trade-card":
            let comparison = trade.comparison
            let wanted = comparison.ours.rows.first { $0.card.card.id == id(DebugLaunch.card ?? "") }
            trade.opened = (wanted ?? comparison.ours.rows.first)?.id
        case "trade-choose": model.receive(ScanUpdate(event: .choose(choices), present: true))
        case "trade-removed":
            // Past the pause after a change.
            Task {
                try? await Task.sleep(for: .seconds(ScanModel.pause + 0.2))
                if let id = trade.latestID { trade.remove(id) }
            }
        case "trade-done", "trade-attention", "trade-finished", "trade-undo", "trade-changed":
            if DebugLaunch.screen == "trade-attention" { needAttention(portfolio: portfolio, trade: trade) }
            Task {
                // Past the pauses after a change, as above.
                func pause() async { try? await Task.sleep(for: .seconds(ScanModel.pause + 0.2)) }
                await pause()
                guard trade.review() else { return }
                await pause()
                if DebugLaunch.screen == "trade-changed", let id = trade.plan?.ours.first?.card.card.id {
                    for entry in portfolio.entries where entry.card.id == id { portfolio.remove(entry) }
                }
                guard DebugLaunch.screen == "trade-finished" || DebugLaunch.screen == "trade-undo", let plan = trade.plan, trade.finish(plan) else { return }
                if DebugLaunch.screen == "trade-undo" { trade.closeReview() }
            }
        default: break
        }
    }

    /// One of our cards that isn't in the portfolio, one that is only there in another version and one in another condition.
    private static func needAttention(portfolio: Portfolio, trade: Trade) {
        var seen = Set<String>()
        var rows = trade.comparison.ours.rows.map(\.card).filter { seen.insert($0.card.id).inserted }
        // In another version: chosen for the trade, one that there is no copy of.
        if let index = rows.firstIndex(where: { card in card.card.versions.contains { portfolio.owned(card.card.id)[$0] == nil } }) {
            let card = rows.remove(at: index)
            if let version = card.card.versions.first(where: { portfolio.owned(card.card.id)[$0] == nil }) { trade.setVersion(version, of: card.id) }
        }
        // Gone from the portfolio since it was scanned.
        if let card = rows.popLast() {
            for entry in portfolio.entries where entry.card.id == card.card.id { portfolio.remove(entry) }
        }
        // Said to be in another condition than the copy.
        if let card = rows.first { trade.setCondition(card.condition == "poor" ? "played" : "poor", of: card.id) }
    }

    /// The cards of the sample portfolio.
    static func sampleCards() -> [Card] {
        let entries = (try? SampleData.database(asian: true, invented: DebugLaunch.invented).entries()) ?? []
        return entries.map { Card($0.card) }
    }
}
