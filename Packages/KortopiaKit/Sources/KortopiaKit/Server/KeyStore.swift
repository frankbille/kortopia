import Foundation
import Security
import os

/// The key of a session, and when we got it.
struct SavedKey: Codable, Equatable, Sendable {
    var key: String
    var since: Date
}

/// Where the keys are kept. Each belongs to one account on this phone, by the account's own id, so a key can't be used for another's data.
protocol KeyStore: Sendable {
    func read(_ account: String) -> SavedKey?
    func save(_ key: SavedKey, for account: String) throws
    func delete(_ account: String)
    /// The keychain outlives the app: what is there after it was deleted belongs to nobody.
    func deleteAll(except account: String?)
}

struct Keychain: KeyStore {
    struct Failed: Error { let status: OSStatus }

    var service = "dk.frankbille.kortopia.session"

    private func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account, kSecUseDataProtectionKeychain: true]
    }

    func read(_ account: String) -> SavedKey? {
        var result: CFTypeRef?
        let query = query(account).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(SavedKey.self, from: data)
    }

    func save(_ key: SavedKey, for account: String) throws {
        // Not in backups and not on the user's other devices: each signs in for itself. Readable while the phone is locked, so that a sync that
        // runs when the screen goes dark can finish.
        let values: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(key), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(account) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query(account).merging(values) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failed(status: status) }
    }

    func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }

    func deleteAll(except account: String?) {
        let all: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecUseDataProtectionKeychain: true,
                                    kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true]
        var result: CFTypeRef?
        guard SecItemCopyMatching(all as CFDictionary, &result) == errSecSuccess, let items = result as? [[CFString: Any]] else { return }
        for case let found as String in items.map({ $0[kSecAttrAccount] }) where found != account { delete(found) }
    }
}

/// For tests and previews.
final class KeysInMemory: KeyStore {
    private let keys = OSAllocatedUnfairLock(initialState: [String: SavedKey]())
    func read(_ account: String) -> SavedKey? { keys.withLock { $0[account] } }
    func save(_ key: SavedKey, for account: String) throws { keys.withLock { $0[account] = key } }
    func delete(_ account: String) { keys.withLock { $0[account] = nil } }
    func deleteAll(except account: String?) { keys.withLock { keys in keys = keys.filter { $0.key == account } } }
}
