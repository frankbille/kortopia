import CardScanner
import CoreImage
import Foundation
import Synchronization

/// What a card source writes to `.build/catalog/<language>.json`.
struct Catalog: Decodable {
    struct Set: Decodable {
        let id, name, releaseDate: String
        let official: Int
        let cards: [CardEntry]
    }
    let language: String
    let sets: [Set]
}

func referenceImage(_ ref: String) throws -> CIImage {
    let linked = shared.appendingPathComponent("scanner/pictures/\(ref)")
    let url = FileManager.default.fileExists(atPath: linked.path) ? linked : shared.appendingPathComponent("images/\(ref).high.webp")
    guard let image = CIImage(contentsOf: url) else { throw CardDataError(file: url.path, reason: "cannot be read") }
    return image
}

/// Artwork print followed by full-card print, per reference image.
func fingerprints(_ refs: [String]) throws -> [String: [Float]] {
    let results = Mutex<[String: Result<[Float], Error>]>([:])
    let workers = 4
    DispatchQueue.concurrentPerform(iterations: workers) { w in
        let recognizer = CardRecognizer()
        for i in stride(from: w, to: refs.count, by: workers) {
            let result = autoreleasepool {
                Result {
                    let p = try recognizer.fingerprints(recognizer.render(referenceImage(refs[i])))
                    guard p.art.count == fingerprintLength else { throw CardDataError(file: refs[i], reason: "fingerprint length \(p.art.count)") }
                    return p.art + p.full
                }
            }
            results.withLock { $0[refs[i]] = result }
        }
    }
    return try results.withLock { try $0.mapValues { try $0.get() } }
}

func index(allowRemoval: Bool, force: Bool) throws {
    let files = FileManager.default
    let folder = cardData.deletingLastPathComponent().appendingPathComponent(".build/catalog")
    let catalogs = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
        .map { try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: $0)) }
    let sets = catalogs.flatMap { c in
        c.sets.map { CardSet(id: $0.id, name: $0.name, releaseDate: $0.releaseDate, language: c.language, official: $0.official, cards: $0.cards) }
    }
    guard !sets.isEmpty else { throw CardDataError(file: folder.path, reason: "no cards") }
    let existing = try CardIndex.sets(in: cardData, current: false)
    let languages = Set(catalogs.map(\.language))
    func ids(_ sets: [CardSet]) -> Set<String> { Set(sets.flatMap { s in s.cards.map { "\(s.language)/\($0.id)" } }) }
    let before = ids(existing), after = ids(sets + existing.filter { !languages.contains($0.language) })
    let dropped = before.subtracting(after).sorted()
    if !dropped.isEmpty && !allowRemoval {
        fail("refusing to drop \(dropped.count) card ids that saved portfolios may point to (--allow-removal to do it anyway):\n" + dropped.joined(separator: "\n"))
    }

    func url(_ set: CardSet, _ type: String) -> URL { cardData.appendingPathComponent("\(set.language)/\(set.id).\(type)") }
    var changed = 0
    for set in sets {
        let json = try set.encoded()
        // Fingerprints already made, by reference image.
        var known: [String: [Float]] = [:]
        let old = existing.first { $0.language == set.language && $0.id == set.id }
        let oldPrints = try? Data(contentsOf: url(set, "prints"))
        if !force, let old, let oldPrints, old.geometry == set.geometry, old.visionRevision == set.visionRevision,
           let p = try? Prints.decode(oldPrints, file: set.id), p.rows == old.rows, p.dim == fingerprintLength {
            if (try? Data(contentsOf: url(set, "json"))) == json { continue }
            for (row, ref) in old.cards.flatMap(\.refs).enumerated() {
                known[ref] = Array(p.values[row * p.dim * 2..<(row + 1) * p.dim * 2])
            }
        }
        let refs = set.cards.flatMap(\.refs)
        known.merge(try fingerprints(Set(refs).filter { known[$0] == nil }.sorted())) { a, _ in a }
        let prints = Prints.encode(refs.flatMap { known[$0]! }, dim: fingerprintLength)
        try files.createDirectory(at: cardData.appendingPathComponent(set.language), withIntermediateDirectories: true)
        if prints != oldPrints { try prints.write(to: url(set, "prints"), options: .atomic) }
        try json.write(to: url(set, "json"), options: .atomic)
        changed += 1
        print("  \(set.language)/\(set.id) \(set.name): \(set.cards.count) cards, \(refs.count) images")
    }
    for set in existing where languages.contains(set.language) && !sets.contains(where: { $0.language == set.language && $0.id == set.id }) {
        try files.removeItem(at: url(set, "json"))
        try files.removeItem(at: url(set, "prints"))
        changed += 1
        print("  removed \(set.language)/\(set.id)")
    }

    let added = after.subtracting(before).sorted()
    print("\(after.count) cards in CardData; \(changed) sets written, \(added.count) cards added, \(dropped.count) removed")
    for id in added.prefix(before.isEmpty ? 0 : 1000) { print("  + \(id)") }
}
