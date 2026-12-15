import Foundation
import FreefallClient
import Security

/// API keys live in the login Keychain as generic passwords. They are never
/// read back into the UI, only "Saved in Keychain".
enum KeychainStore {
    static let service = "dev.openskydive.app"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func save(_ value: String, account: String) -> Bool {
        let query = query(account)
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked]
        return KeychainWrite.save(
            update: { SecItemUpdate(query as CFDictionary, attributes as CFDictionary) },
            insert: { SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) }
        )
    }

    /// Only for handing the key to the brain process; never shown in the UI.
    static func read(account: String) -> String? {
        let q = query(account).merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { _, new in new }
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func has(account: String) -> Bool {
        SecItemCopyMatching(query(account).merging([kSecReturnAttributes as String: true]) { _, new in new } as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func delete(account: String) -> Bool { SecItemDelete(query(account) as CFDictionary) == errSecSuccess }
}
