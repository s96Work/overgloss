import Foundation
import OverglossCore
import Security

/// The cloud engine's key in the user's login keychain. macOS never syncs that one, and it needs no developer
/// account. The newer keychain, which iCloud syncs from, would refuse an app without one.
///
/// macOS remembers which app wrote the key, by its signature. After an update signed with another certificate, or with
/// none, it asks the user before it lets the new version read it.
public struct KeychainStore: CloudKeyStoring {
    private let service: String

    /// Tests use a name of their own.
    public init(service: String = "app.overgloss.mac.claude") { self.service = service }

    private var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key",
            kSecAttrSynchronizable: false,
        ]
    }

    public func read() throws -> CloudKey? {
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &found) {
        case errSecSuccess:
            // Something else under our name is as good as none.
            return (found as? Data).flatMap { try? CloudKey(pasted: String(decoding: $0, as: UTF8.self)) }
        case errSecItemNotFound: return nil
        default: throw OverglossError.cloud(.keyUnreadable)
        }
    }

    /// Looks without reading the key, so macOS never asks the user anything. False only when it is surely gone: a
    /// keychain that is locked must not turn the engine off.
    public func hasKey() -> Bool {
        var query = item
        query[kSecReturnAttributes] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &found) != errSecItemNotFound
    }

    /// A new item each time, so that it belongs to the version of the app that runs now.
    public func save(_ key: CloudKey) throws {
        try remove()
        var new = item
        new[kSecAttrLabel] = "Overgloss: Claude API key"
        new[kSecValueData] = key.use { Data($0.utf8) }
        guard SecItemAdd(new as CFDictionary, nil) == errSecSuccess else { throw OverglossError.cloud(.keyNotSaved) }
    }

    public func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw OverglossError.cloud(.keyUnreadable) }
    }
}
