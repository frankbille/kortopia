import Accelerate
import Foundation
import Synchronization

/// Card data that could not be read.
public struct CardDataError: LocalizedError, CustomStringConvertible, Sendable {
    public let file: String
    public let reason: String
    package init(file: String, reason: String) { (self.file, self.reason) = (file, reason) }
    public var description: String { "\(file): \(reason)" }
    public var errorDescription: String? { description }
}

/// One card as stored: what its set doesn't already say.
package struct CardEntry: Codable, Equatable, Sendable {
    /// The card id without the language.
    package var id: String
    package var name: String
    package var number: String
    package var refs: [String]
    package var printed: String?
    package var versions: [String]
    /// Where TCGdex has the picture. Only for the tools.
    package var image: String?
    /// Left out of the file when false.
    package var reprinted: Bool?
    /// Left out of the file when false.
    package var stamped: Bool?
    package var illustrator: String?

    package init(id: String, name: String, number: String, refs: [String], printed: String?, versions: [String] = [], image: String? = nil, reprinted: Bool? = nil, stamped: Bool? = nil, illustrator: String? = nil) {
        self.id = id
        self.name = name
        self.number = number
        self.refs = refs
        self.printed = printed
        self.versions = versions
        self.image = image
        self.reprinted = reprinted
        self.stamped = stamped
        self.illustrator = illustrator
    }
}

/// Length of one fingerprint from Vision revision 2.
package let fingerprintLength = 768

/// `CardData/<language>/<setID>.json`, next to `<setID>.prints`.
package struct CardSet: Codable, Equatable, Sendable {
    package var id: String
    package var name: String
    package var releaseDate: String
    package var language: String
    package var official: Int
    package var geometry: Int
    package var visionRevision: Int
    package var cards: [CardEntry]

    package init(id: String, name: String, releaseDate: String, language: String, official: Int, cards: [CardEntry]) {
        self.id = id
        self.name = name
        self.releaseDate = releaseDate
        self.language = language
        self.official = official
        self.geometry = CardGeometry.version
        self.visionRevision = CardGeometry.visionRevision
        self.cards = cards
    }

    package var rows: Int { cards.reduce(0) { $0 + $1.refs.count } }

    package func card(_ e: CardEntry) -> Card {
        Card(id: "\(language)/\(e.id)", name: e.name, number: e.number, setID: id, setName: name, official: official,
             pictured: !e.refs.isEmpty, printed: e.printed ?? AsianNumber.printed(number: e.number, setID: id, official: official, releaseDate: releaseDate, language: language), versions: e.versions,
             reprinted: e.reprinted ?? false,
             stamped: e.stamped ?? false, illustrator: e.illustrator,
             numberOnRight: AsianNumber.isOnRight(releaseDate: releaseDate, language: language))
    }

    /// One card per line, so that changes read well in git.
    package func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func json(_ v: some Encodable) throws -> String { String(decoding: try encoder.encode(v), as: UTF8.self) }
        let head: [(String, String)] = try [
            ("id", json(id)), ("name", json(name)), ("releaseDate", json(releaseDate)), ("language", json(language)),
            ("official", json(official)), ("geometry", json(geometry)), ("visionRevision", json(visionRevision)),
        ]
        let lines = try cards.map { try json($0) }
        let text = "{\n" + head.map { "\"\($0.0)\": \($0.1),\n" }.joined() + "\"cards\": [\n" + lines.joined(separator: ",\n") + "\n]\n}\n"
        return Data(text.utf8)
    }
}

/// Fingerprints in half precision. Header: "KPRT", version, rows, dim (UInt32, little endian), then per row the
/// artwork print followed by the full-card print. Converted with vImage: Intel Macs have no `Float16`.
package enum Prints {
    static let magic: UInt32 = 0x5452_504B, version: UInt32 = 1
    package static let headerSize = 16

    /// `values` holds `2 * dim` floats per row.
    package static func encode(_ values: [Float], dim: Int) -> Data {
        var data = Data()
        for v in [magic, version, UInt32(values.count / (2 * dim)), UInt32(dim)] {
            withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
        }
        var half = [UInt16](repeating: 0, count: values.count)
        values.withUnsafeBufferPointer { input in
            half.withUnsafeMutableBufferPointer { output in
                var src = buffer(input.baseAddress, values.count), dst = buffer(output.baseAddress, values.count)
                _ = vImageConvert_PlanarFtoPlanar16F(&src, &dst, 0)
            }
        }
        half.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    /// Checks the header and the size. The values are read with `floats`.
    package static func header(_ data: Data, file: String) throws -> (rows: Int, dim: Int) {
        func fail(_ reason: String) -> CardDataError { CardDataError(file: file, reason: reason) }
        guard data.count >= headerSize else { throw fail("too short") }
        let head = data.withUnsafeBytes { raw in (0..<4).map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) } }
        guard head[0] == magic else { throw fail("not a fingerprint file") }
        guard head[1] == version else { throw fail("unknown format version \(head[1])") }
        let rows = Int(head[2]), dim = Int(head[3])
        guard dim > 0, dim <= 1 << 16, rows <= 1 << 24, data.count == headerSize + rows * dim * 4 else {
            throw fail("size does not match \(rows) rows of dimension \(dim)")
        }
        return (rows, dim)
    }

    /// Converts `count` values, beginning at the byte `offset`.
    package static func floats(_ data: Data, at offset: Int, count: Int, into output: UnsafeMutablePointer<Float>) {
        guard count > 0 else { return }
        data.withUnsafeBytes { raw in
            var src = buffer(raw.baseAddress!.advanced(by: offset).assumingMemoryBound(to: UInt16.self), count)
            var dst = buffer(output, count)
            _ = vImageConvert_Planar16FtoPlanarF(&src, &dst, 0)
        }
    }

    package static func decode(_ data: Data, file: String) throws -> (rows: Int, dim: Int, values: [Float]) {
        let (rows, dim) = try header(data, file: file)
        let values = [Float](unsafeUninitializedCapacity: rows * dim * 2) { buffer, count in
            count = rows * dim * 2
            if let base = buffer.baseAddress { floats(data, at: headerSize, count: count, into: base) }
        }
        return (rows, dim, values)
    }

    private static func buffer<T>(_ p: UnsafePointer<T>?, _ count: Int) -> vImage_Buffer {
        vImage_Buffer(data: UnsafeMutableRawPointer(mutating: p), height: 1, width: vImagePixelCount(count), rowBytes: count * MemoryLayout<T>.stride)
    }
}

extension CardIndex {
    /// Loads every set of every language: `<directory>/<language>/<setID>.json` and `.prints`. Only for `cardtool`: the app has a database.
    package convenience init(directory: URL, languages: [String] = []) throws {
        var parts: [Language] = [], dim = 0
        for (language, sets) in Dictionary(grouping: try Self.sets(in: directory), by: \.language).sorted(by: { Self.place($0.key) < Self.place($1.key) })
            where languages.isEmpty || languages.contains(language) {
            var cards: [Card] = [], prints: [(data: Data, offset: Int, rows: Int)] = [], owners: [Int32] = []
            for set in sets {
                let file = "\(set.language)/\(set.id).prints"
                guard let data = try? Data(contentsOf: directory.appendingPathComponent(file), options: .mappedIfSafe) else { throw CardDataError(file: file, reason: "missing") }
                let found = try Prints.header(data, file: file)
                guard found.rows == set.rows else { throw CardDataError(file: file, reason: "\(found.rows) rows, but the set lists \(set.rows) images") }
                if dim > 0, found.dim != dim { throw CardDataError(file: file, reason: "dimension \(found.dim), others have \(dim)") }
                dim = found.dim
                for (i, card) in set.cards.enumerated() { owners += card.refs.map { _ in Int32(cards.count + i) } }
                cards += set.cards.map(set.card)
                prints.append((data, Prints.headerSize, found.rows))
            }
            parts.append(Language(language: language, cards: cards, prints: prints, owners: owners))
        }
        guard dim > 0 else { throw CardDataError(file: directory.path, reason: "no card data") }
        try self.init(parts, dim: dim)
    }

    private static func place(_ language: String) -> String { language == "en" ? "" : language }

    /// The set files, oldest first within each language. Other files are ignored. They are read side by side.
    /// - Parameter current: refuse sets built with other crop regions or another Vision revision.
    package static func sets(in directory: URL, current: Bool = true) throws -> [CardSet] {
        let files = FileManager.default
        var found: [(language: String, name: String)] = []
        for language in try files.contentsOfDirectory(atPath: directory.path).sorted() {
            let folder = directory.appendingPathComponent(language)
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            let names = try files.contentsOfDirectory(atPath: folder.path)
            for name in names where name.hasSuffix(".prints") && !names.contains(String(name.dropLast(6)) + "json") {
                throw CardDataError(file: "\(language)/\(name)", reason: "has no .json file")
            }
            found += names.sorted().filter { $0.hasSuffix(".json") }.map { (language, $0) }
        }
        let read = Mutex<[Int: Result<CardSet, CardDataError>]>([:]), names = found
        DispatchQueue.concurrentPerform(iterations: found.count) { i in
            let (language, name) = names[i], file = "\(language)/\(name)"
            let result = Result { () throws(CardDataError) -> CardSet in
                let set: CardSet
                do {
                    set = try JSONDecoder().decode(CardSet.self, from: Data(contentsOf: directory.appendingPathComponent(file)))
                } catch {
                    throw CardDataError(file: file, reason: "cannot be read: \(error)")
                }
                guard set.language == language, "\(set.id).json" == name else { throw CardDataError(file: file, reason: "is set \(set.language)/\(set.id)") }
                guard !current || (set.geometry == CardGeometry.version && set.visionRevision == CardGeometry.visionRevision) else {
                    throw CardDataError(file: file, reason: "built for other crop regions or another Vision revision; rebuild the index")
                }
                return set
            }
            read.withLock { $0[i] = result }
        }
        let sets = try read.withLock { read in try found.indices.map { try read[$0]!.get() } }
        return sets.sorted { ($0.language, $0.releaseDate, $0.id) < ($1.language, $1.releaseDate, $1.id) }
    }
}
