import Foundation
import Security

/// Tokens, in the Keychain.
///
/// Not UserDefaults: that is a plist, and anybody with an unencrypted backup can
/// read it. `AfterFirstUnlock` rather than `WhenUnlocked` so a background sync
/// works with the phone in a pocket.
enum Keychain {
    static func store(_ token: String, for instance: UUID) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "se.retrohive.token",
            kSecAttrAccount as String: instance.uuidString,
        ]
        SecItemDelete(query as CFDictionary)

        var insert = query
        insert[kSecValueData as String] = Data(token.utf8)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let status = SecItemAdd(insert as CFDictionary, nil)
        guard status == errSecSuccess else {
            // APIClient.Failure, not a type of its own: a failed keychain write
            // stops a sign-in, and the sign-in screen already knows how to show
            // one of those.
            throw APIClient.Failure.transport("Could not save the token (\(status)).")
        }
    }

    static func read(for instance: UUID) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "se.retrohive.token",
            kSecAttrAccount as String: instance.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(for instance: UUID) throws {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "se.retrohive.token",
            kSecAttrAccount as String: instance.uuidString,
        ] as CFDictionary)
    }
}
