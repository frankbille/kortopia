import Foundation
import ImageIO

public enum CardImageSize: String, Sendable { case low, high }

/// Card images by base URL: from the folder bundled with the app, else from disk, else downloaded and kept.
public actor CardImageStore {
    private let directory: URL
    private let bundled: URL?
    private let transport: Transport
    private var running: [String: Task<Data, any Error>] = [:]

    /// `bundled` holds small images named "<ref>.webp". `directory` is left out of device backups,
    /// so it must hold nothing but these images.
    public init(directory: URL, bundled: URL? = nil) {
        self.init(directory: directory, bundled: bundled, transport: HTTP.transport)
    }

    public init(directory: URL, bundled: URL? = nil, transport: @escaping Transport) {
        self.directory = directory
        self.bundled = bundled
        self.transport = transport
        Self.prepare(directory)
    }

    /// What is on the device already, for the first render.
    public nonisolated func stored(_ image: String, size: CardImageSize) -> Data? {
        if size == .low, let bundled, let ref = Self.bundledRef(image),
           let data = try? Data(contentsOf: bundled.appending(path: ref + ".webp")) {
            return data
        }
        return try? Data(contentsOf: file(image, size))
    }

    public func data(for image: String, size: CardImageSize) async throws -> Data {
        if let data = stored(image, size: size) { return data }
        let file = file(image, size)
        let key = file.lastPathComponent
        if let task = running[key] { return try await task.value }
        let task = Task { [transport, directory] in
            guard let url = URL(string: "\(image)/\(size.rawValue).webp") else { throw URLError(.badURL) }
            let data = try await HTTP.get(url, using: transport)
            guard Self.isImage(data) else { throw URLError(.cannotDecodeContentData) }
            Self.prepare(directory)
            // If the disk is full the image is still shown; it is downloaded again next time.
            try? data.write(to: file, options: .atomic)
            return data
        }
        running[key] = task
        defer { running[key] = nil }
        return try await task.value
    }

    /// ".../en/sv/sv08.5/001" -> "sv08.5-001". Only English images are bundled.
    static func bundledRef(_ image: String) -> String? {
        guard let path = URL(string: image)?.pathComponents.filter({ $0 != "/" }),
              path.count == 4, path[0] == "en" else { return nil }
        return "\(path[2])-\(path[3])"
    }

    private nonisolated func file(_ image: String, _ size: CardImageSize) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let name = image.addingPercentEncoding(withAllowedCharacters: allowed) ?? "image"
        return directory.appending(path: "\(name)-\(size.rawValue).webp")
    }

    private static func prepare(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Rejects error pages and cut-off downloads.
    private static func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }
}
