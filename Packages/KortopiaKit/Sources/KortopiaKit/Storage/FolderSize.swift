import Foundation

/// How much some files take.
public struct FolderSize: Equatable, Sendable {
    public var files: Int
    /// What is in them, which is a little less than the room they take on the disk.
    public var bytes: Int64

    public init(files: Int = 0, bytes: Int64 = 0) { (self.files, self.bytes) = (files, bytes) }

    /// The files in these folders and the ones below them. A folder that isn't there has none, and links aren't followed.
    ///
    /// There can be tens of thousands of them, so it is counted behind everything else, and given up when the caller is cancelled.
    public static func of(_ folders: [URL]) async throws -> FolderSize {
        try Task.checkCancellation()
        let count = Task.detached(priority: .utility) { try counted(folders) }
        return try await withTaskCancellationHandler { try await count.value } onCancel: { count.cancel() }
    }

    private static func counted(_ folders: [URL]) throws -> FolderSize {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        var size = FolderSize()
        for folder in folders {
            guard let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { continue }
            var more = true
            while more {
                try Task.checkCancellation()
                // In batches, so that what was asked about each file doesn't pile up.
                autoreleasepool {
                    for _ in 0..<500 {
                        guard let url = found.nextObject() as? URL else { return more = false }
                        // A file can go away while this runs.
                        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
                        size.files += 1
                        size.bytes += Int64(values.fileSize ?? 0)
                    }
                }
            }
        }
        try Task.checkCancellation()
        return size
    }
}
