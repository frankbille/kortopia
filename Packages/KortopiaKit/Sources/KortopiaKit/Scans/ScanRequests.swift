import CryptoKit
import Foundation

/// The requests about what came of scans. Who may be asked what, and when, is the app's to decide.
public extension ServerConnection {
    /// Does the server take what came of scans? Not one from before it could.
    func takesScanResults() async throws -> Bool {
        struct Info: Decodable { var scanResults: Bool? }
        let info: Info = try await get("/server")
        return info.scanResults ?? false
    }

    func scanCollection() async throws -> ScanCollection { try await get("/me/scans") }

    /// - Parameter collection: the number of the one they belong to. If it isn't that any more, nothing is saved.
    func send(_ scans: [SentScan], to collection: Int64) async throws -> TakenScans {
        struct Message: Encodable { var collection: Int64, scans: [SentScan] }
        return try await post("/me/scans", Message(collection: collection, scans: scans))
    }

    func send(_ replays: [SentReplay], to collection: Int64) async throws -> TakenScans {
        struct Message: Encodable { var collection: Int64, replays: [SentReplay] }
        return try await post("/me/scans/replays", Message(collection: collection, replays: replays))
    }

    /// All of the user's, also those from other devices. Gives the new, empty collection.
    func deleteScans() async throws -> ScanCollection { try ServerClient.decode(await data("DELETE", "/me/scans")) }
}

public extension UUID {
    /// Version 5: the same name in the same namespace always gives the same id.
    init(_ name: String, in namespace: UUID) {
        let hash = withUnsafeBytes(of: namespace.uuid) { Array(Insecure.SHA1.hash(data: Data($0) + Data(name.utf8))) }
        self.init(uuid: (hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6] & 0x0F | 0x50, hash[7], hash[8] & 0x3F | 0x80, hash[9],
                         hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]))
    }
}
