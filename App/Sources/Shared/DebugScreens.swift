import CardScanner
import Foundation
import KortopiaKit

/// Puts the app into the state that a launch argument asks for, through the same calls as the recogniser makes.
enum DebugScreens {
    static var tab: AppTab {
        switch DebugLaunch.screen {
        case "portfolio", "set", "set-card", "set-unknown", "card", "conditions", "condition-help", "portfolio-empty", "database-error",
             "settings", "currency", "sign-in-again", "first-sync", "no-answer": .portfolio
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
            default: try SampleData.database(history: DebugLaunch.history)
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
        let home = Home(account: account, portfolio: portfolio, catalog: catalog, images: CardImages(catalog: catalog, store: pictures), sync: sync,
                        scans: screen == "settings" ? sampleScans() : nil)
        prepare(portfolio: portfolio, scanner: home.scanner)
        return home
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

    /// Whole sets for the sample cards, from the scanner's own files, as the server isn't there to ask.
    private static func sampleSets() -> [CatalogSet] {
        struct File: Decodable {
            struct Entry: Decodable { var id, name, number: String, versions: [String] }
            var id, name, releaseDate: String, official: Int, cards: [Entry]
        }
        let ids = Set(sampleCards().map(\.setID) + [DebugLaunch.set].compactMap(\.self)).subtracting(DebugLaunch.screen == "set-unknown" ? [DebugLaunch.set ?? "sv03.5"] : [])
        return ids.sorted().compactMap { id in
            guard let url = Bundle.main.resourceURL?.appending(path: "CardData/en/\(id).json"), let data = try? Data(contentsOf: url),
                  let set = try? JSONDecoder().decode(File.self, from: data) else { return nil }
            return CatalogSet(id: "en/\(set.id)", name: set.name, releaseDate: set.releaseDate, official: set.official, cards: set.cards.map {
                SavedCard(Card(id: "en/\($0.id)", name: $0.name, number: $0.number, setID: set.id, setName: set.name, official: set.official, refs: [], printed: nil, versions: $0.versions))
            })
        }
    }

    /// Also for a user who is signed in, whose portfolio is then the real one.
    static func prepare(portfolio: Portfolio, scanner: Scanner) {
        guard DebugLaunch.preview || DebugLaunch.screen != nil else { return }
        let cards = sampleCards()
        let model = scanner.model
        /// By name, or by the id after the language.
        func sample(_ name: String) -> Card? { cards.first { $0.name == name || $0.id == "en/\(name)" } }
        func found(_ name: String) {
            guard let card = sample(name) else { return }
            model.receive(ScanUpdate(event: .accept(card, how: .number), present: true))
        }
        /// Past the pause after a tap, which a launch doesn't wait for.
        func add(_ version: String? = nil) {
            guard case .found(let result) = model.state else { return }
            portfolio.add(result.card, version: version ?? result.version, scan: result.scan)
        }
        // A card that isn't in the portfolio.
        let mew = Card(id: "en/sv03.5-151", name: "Mew ex", number: "151", setID: "sv03.5", setName: "151", official: 165,
                       refs: ["sv03.5-151"], printed: nil, versions: ["holo"])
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
        case "choose-many":
            var seen = Set<String>()
            model.receive(ScanUpdate(event: .choose(Array(cards.filter { seen.insert($0.id).inserted }.prefix(12))), present: true))
        case "looking": model.receive(ScanUpdate(present: true))
        case "unknown-set": model.receive(ScanUpdate(present: true, unknownNumber: "12/86"))
        case "denied": scanner.camera = .denied
        case "recent":
            recent()
        case nil, "scan":
            found(DebugLaunch.card ?? "Eevee")
            if DebugLaunch.add { model.add() }
        default: break
        }
    }

    /// The cards of the sample portfolio.
    static func sampleCards() -> [Card] {
        let entries = (try? SampleData.database().entries()) ?? []
        return entries.map { entry in
            let saved = entry.card, number = saved.number.split(separator: "/")
            return Card(id: saved.id, name: saved.name, number: String(number[0]), setID: saved.setID, setName: saved.setName,
                        official: number.count > 1 ? Int(number[1]) ?? 0 : 0, refs: [String(saved.id.dropFirst(3))], printed: nil,
                        versions: saved.versions)
        }
    }
}
