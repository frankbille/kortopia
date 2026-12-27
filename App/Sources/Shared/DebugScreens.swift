import CardScanner
import KortopiaKit

/// Puts the app into the state that a launch argument asks for, through the same calls as the recogniser makes.
enum DebugScreens {
    static var tab: AppTab {
        switch DebugLaunch.screen {
        case "portfolio", "card", "portfolio-empty", "database-error": .portfolio
        default: .scan
        }
    }

    static func prepare(portfolio: Portfolio, scanner: Scanner) {
        guard DebugLaunch.preview || DebugLaunch.screen != nil else { return }
        let cards = sampleCards()
        let model = scanner.model
        /// By name, or by the id after the language.
        func found(_ name: String) {
            guard let card = cards.first(where: { $0.name == name || $0.id == "en/\(name)" }) else { return }
            model.receive(ScanUpdate(event: .accept(card, how: .number), present: true))
        }
        switch DebugLaunch.screen {
        case "choose":
            model.receive(ScanUpdate(event: .choose(cards.filter { ["Charizard ex", "Pikachu"].contains($0.name) }), present: true))
        case "choose-many":
            var seen = Set<String>()
            model.receive(ScanUpdate(event: .choose(Array(cards.filter { seen.insert($0.id).inserted }.prefix(12))), present: true))
        case "looking": model.receive(ScanUpdate(present: true))
        case "unknown-set": model.receive(ScanUpdate(present: true, unknownNumber: "12/86"))
        case "denied": scanner.camera = .denied
        case "recent":
            found("Charizard ex")
            found("Pikachu")
            found("Umbreon ex")
            found("Eevee")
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
