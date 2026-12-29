import Foundation
import ImageIO

public enum CardImageSize: String, Sendable { case small, large }

/// Card pictures: kept on disk once they have been shown, until the user deletes them. A new picture of a card has another version, and takes
/// the old one's place when it has come; until then the old one is shown.
public actor CardImageStore {
    /// How a picture is fetched.
    public typealias Source = @Sendable (_ cardID: String, CardImageSize, _ version: String) async throws -> Data

    private let folder: URL
    private let source: Source
    private var running: [URL: Task<Data, any Error>] = [:]

    public init(folder: URL, source: @escaping Source) {
        self.folder = folder
        self.source = source
    }

    /// From the server, as the user who is signed in.
    public init(folder: URL, server: ServerConnection) {
        self.init(folder: folder) { cardID, size, version in
            let parts = cardID.split(separator: "/", maxSplits: 1).map(ServerAddress.encoded)
            guard parts.count == 2 else { throw ServerError.unreadable }
            return try await server.data("GET", "/images/\(parts[0])/\(parts[1])/\(size.rawValue)", query: [URLQueryItem(name: "v", value: version)])
        }
    }

    /// What is on the device already, for the first render.
    /// - Parameter version: nil if the card list has none, or hasn't come. A picture from before is still shown.
    public nonisolated func stored(_ cardID: String, _ size: CardImageSize, version: String?) -> Data? {
        let folder = folder(of: cardID)
        if let version, let data = try? Data(contentsOf: folder.appending(path: Self.name(size, version))) { return data }
        return Self.files(in: folder, size).first.flatMap { try? Data(contentsOf: $0) }
    }

    public func data(for cardID: String, _ size: CardImageSize, version: String) async throws -> Data {
        let folder = folder(of: cardID), file = folder.appending(path: Self.name(size, version))
        if let data = try? Data(contentsOf: file) { return data }
        if let task = running[file] { return try await task.value }
        // Only those from before: a newer one can come while this is on its way.
        let old = Self.files(in: folder, size)
        let task = Task { [source] in
            let data = try await source(cardID, size, version)
            guard Self.isImage(data) else { throw ServerError.unreadable }
            // If the disk is full the picture is still shown; it is fetched again next time.
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? data.write(to: file, options: .atomic)) != nil {
                for other in old where other.lastPathComponent != file.lastPathComponent { try? FileManager.default.removeItem(at: other) }
            }
            return data
        }
        running[file] = task
        defer { running[file] = nil }
        return try await task.value
    }

    /// What the pictures take, also what a deletion that was cut off has left. Downloads don't wait for it.
    public nonisolated func size() async throws -> FolderSize { try await FolderSize.of([folder] + Self.deleted(folder)) }

    /// Deletes all the pictures, and nothing else: the cards and prices are beside them.
    ///
    /// Their folder is renamed first, so that they are gone all at once. A picture that is on its way then lands in a new folder, or is shown
    /// without being kept. The removal goes on when the caller is cancelled, and downloads don't wait for it.
    public func deleteAll() async {
        let folder = folder
        // Without pictures there is nothing to rename.
        try? FileManager.default.moveItem(at: folder, to: folder.deletingLastPathComponent().appending(path: Self.deletedName(folder) + UUID().uuidString))
        await Task.detached(priority: .utility) {
            for left in Self.deleted(folder) { try? FileManager.default.removeItem(at: left) }
        }.value
    }

    /// The folders that are on their way out, also from a deletion that was cut off.
    private static func deleted(_ folder: URL) -> [URL] {
        let parent = folder.deletingLastPathComponent(), start = deletedName(folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        return names.filter { $0.hasPrefix(start) }.map { parent.appending(path: $0) }
    }

    private static func deletedName(_ folder: URL) -> String { "\(folder.lastPathComponent)-deleted-" }

    /// One folder for each card: "en/sv01-001". An id can have characters that a file can't.
    private nonisolated func folder(of cardID: String) -> URL {
        cardID.split(separator: "/", maxSplits: 1).reduce(folder) { $0.appending(path: ServerAddress.encoded($1)) }
    }

    private static func name(_ size: CardImageSize, _ version: String) -> String { "\(size.rawValue)-\(ServerAddress.encoded(version).suffix(100))" }

    private static func files(in folder: URL, _ size: CardImageSize) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(size.rawValue + "-") }.map { folder.appending(path: $0) }
    }

    /// Rejects error pages. That a download is whole, HTTP takes care of.
    private static func isImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }
}
