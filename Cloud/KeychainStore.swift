import Foundation
import Security

/// Stores Xiaomi credentials in the system Keychain only.
/// Passwords and serviceTokens are never written to UserDefaults or disk.
enum KeychainStore {
    private static let service = "dev.mihealth.ios"

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
    }

    static func set(_ value: String, for account: String) {
        let data = Data(value.utf8)
        let q = query(account) as CFDictionary
        SecItemDelete(q)
        var add = query(account)
        add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess {
            NSLog("[KeychainStore] SecItemAdd failed: %d", status)
        }
    }

    static func get(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }

    static func saveCredentials(_ creds: MiCredentials) {
        guard let data = try? JSONEncoder().encode(creds),
              let json = String(data: data, encoding: .utf8) else { return }
        set(json, for: "mi_credentials")
    }

    static func loadCredentials() -> MiCredentials? {
        guard let json = get("mi_credentials"), let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MiCredentials.self, from: data)
    }

    static func clearCredentials() {
        delete("mi_credentials")
        delete("device_id")
    }
}
