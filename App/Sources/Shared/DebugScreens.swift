import CardScanner
import KortopiaKit

/// Puts the app into the state that a launch argument asks for, through the same calls as the recogniser makes.
enum DebugScreens {
    static var tab: AppTab {
        switch DebugLaunch.screen {
        case "portfolio", "set", "set-card", "set-unknown", "card", "portfolio-empty", "database-error": .portfolio
        default: .scan
        }
    }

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
                       refs: ["sv03.5-151"], printed: nil, versions: ["holo"], image: nil)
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
                        versions: saved.versions, image: saved.image)
        }
    }
}
