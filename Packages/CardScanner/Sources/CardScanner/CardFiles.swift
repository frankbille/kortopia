import Accelerate
import Foundation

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
    package var image: String?

    package init(id: String, name: String, number: String, refs: [String], printed: String?, versions: [String] = [], image: String? = nil) {
        self.id = id
        self.name = name
        self.number = number
        self.refs = refs
        self.printed = printed
        self.versions = versions
        self.image = image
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
             refs: e.refs, printed: e.printed, versions: e.versions, image: e.image)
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
    static let magic: UInt32 = 0x5452_504B, version: UInt32 = 1, headerSize = 16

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

    package static func decode(_ data: Data, file: String) throws -> (rows: Int, dim: Int, values: [Float]) {
        func fail(_ reason: String) -> CardDataError { CardDataError(file: file, reason: reason) }
        let data = data.startIndex == 0 ? data : Data(data)
        guard data.count >= headerSize else { throw fail("too short") }
        let head = data.withUnsafeBytes { raw in (0..<4).map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) } }
        guard head[0] == magic else { throw fail("not a fingerprint file") }
        guard head[1] == version else { throw fail("unknown format version \(head[1])") }
        let rows = Int(head[2]), dim = Int(head[3])
        guard dim > 0, dim <= 1 << 16, rows <= 1 << 24, data.count == headerSize + rows * dim * 4 else {
            throw fail("size does not match \(rows) rows of dimension \(dim)")
        }
        let count = rows * dim * 2
        var values = [Float](repeating: 0, count: count)
        if count > 0 {
            data.withUnsafeBytes { raw in
                values.withUnsafeMutableBufferPointer { output in
                    var src = buffer(raw.baseAddress!.advanced(by: headerSize).assumingMemoryBound(to: UInt16.self), count)
                    var dst = buffer(output.baseAddress, count)
                    _ = vImageConvert_Planar16FtoPlanarF(&src, &dst, 0)
                }
            }
        }
        return (rows, dim, values)
    }

    private static func buffer<T>(_ p: UnsafePointer<T>?, _ count: Int) -> vImage_Buffer {
        vImage_Buffer(data: UnsafeMutableRawPointer(mutating: p), height: 1, width: vImagePixelCount(count), rowBytes: count * MemoryLayout<T>.stride)
    }
}
