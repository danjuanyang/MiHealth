import Foundation
import Security

public enum KeychainError: Error, CustomStringConvertible {
    case unexpectedStatus(OSStatus)

    public var description: String {
        switch self {
        case .unexpectedStatus(let status):
            return "Keychain operation failed with OSStatus \(status)"
        }
    }
}

/// 小米登录凭证等敏感信息只存钥匙串，不进 SQLite 与备份文件。
public protocol CredentialStoring: Sendable {
    func get(_ account: String) throws -> String?
    func set(_ value: String, for account: String) throws
    func delete(_ account: String) throws
}

public final class KeychainStore: CredentialStoring, @unchecked Sendable {
    public static let defaultService = "local.mihealth.credentials"

    private let service: String
    private let accessibility: CFString

    public init(
        service: String = KeychainStore.defaultService,
        accessibility: CFString = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ) {
        self.service = service
        self.accessibility = accessibility
    }

    public func get(_ account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
        guard let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func set(_ value: String, for account: String) throws {
        let data = Data(value.utf8)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemCopyMatching(base.merging([kSecReturnData as String: false]) { _, new in new } as CFDictionary, nil)
        if status == errSecItemNotFound {
            let add = base.merging([
                kSecValueData as String: data,
                kSecAttrAccessible as String: accessibility,
            ]) { _, new in new }
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
        } else {
            let update = [kSecValueData as String: data]
            let updateStatus = SecItemUpdate(base as CFDictionary, update as CFDictionary)
            guard updateStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(updateStatus) }
        }
    }

    public func delete(_ account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}

/// 仅供单元测试与无钥匙串环境使用。
public final class InMemoryCredentialStore: CredentialStoring, @unchecked Sendable {
    private var storage: [String: String] = [:]

    public init() {}

    public func get(_ account: String) throws -> String? { storage[account] }

    public func set(_ value: String, for account: String) throws { storage[account] = value }

    public func delete(_ account: String) throws { storage.removeValue(forKey: account) }
}
