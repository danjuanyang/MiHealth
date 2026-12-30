import Foundation
import Security

/// 凭据存储抽象（对应参考 `secureCredentials.ts` 的 `MobileCredentialStore`）。
/// `loadCredentials` 读失败/解码失败返回 nil（不崩溃、不抛错）；`saveCredentials` 为事务式：
/// 先写凭据，再按 `persistStableDeviceId` 写/不写稳定 `deviceId`。
protocol CredentialStoring {
    func loadCredentials() -> MiCredentials?
    func saveCredentials(_ creds: MiCredentials, persistStableDeviceId: Bool) throws
    func clearCredentials()
    func getStableDeviceId() -> String?
    func clearStableDeviceId()
}

// MARK: - Keychain 后端抽象（便于单测封装逻辑，不依赖真实钥匙串）

/// Keychain 读取结果语义：成功返回值、未找到、其它错误。
enum KeychainReadResult: Equatable {
    case success(Data)
    case notFound
    case failure(OSStatus)
}

/// Keychain 写入结果语义：成功（新增或更新）、其它错误。
enum KeychainWriteResult: Equatable {
    case success
    case failure(OSStatus)
}

/// Security 框架最小封装：仅按通用密码条目（service + account）操作，供 `KeychainCredentialStore`
/// 注入测试替身；真实实现为 `SystemKeychainClient`。
protocol KeychainClient {
    func read(service: String, account: String) -> KeychainReadResult
    func write(_ data: Data, service: String, account: String, accessible: String) -> KeychainWriteResult
    func delete(service: String, account: String)
}

/// 系统钥匙串实现：`SecItemCopyMatching` / `SecItemUpdate`（未命中时 `SecItemAdd`）/ `SecItemDelete`。
/// 所有条目统一设置 `kSecAttrAccessible`（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`）。
final class SystemKeychainClient: KeychainClient {
    func read(service: String, account: String) -> KeychainReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return .notFound }
        guard status == errSecSuccess else { return .failure(status) }
        guard let data = item as? Data else { return .notFound }
        return .success(data)
    }

    func write(_ data: Data, service: String, account: String, accessible: String) -> KeychainWriteResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessible,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return .success }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = accessible
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            return addStatus == errSecSuccess ? .success : .failure(addStatus)
        }
        return .failure(updateStatus)
    }

    func delete(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        // errSecItemNotFound 视为成功（幂等删除）；其它错误静默忽略，避免登出路径崩溃。
        _ = SecItemDelete(query as CFDictionary)
    }
}

/// 基于 Keychain 的凭据库：service `"com.mihealth.app"`，account `"mi_credentials_v1"` / `"mi_device_id_v1"`；
/// `MiCredentials` 以 JSON 编码存储，`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`。
final class KeychainCredentialStore: CredentialStoring {
    static let service = "com.mihealth.app"
    static let credentialsAccount = "mi_credentials_v1"
    static let deviceIdAccount = "mi_device_id_v1"
    static let accessible: String = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String

    private let client: KeychainClient

    init(client: KeychainClient = SystemKeychainClient()) {
        self.client = client
    }

    func loadCredentials() -> MiCredentials? {
        guard case .success(let data) = client.read(service: Self.service, account: Self.credentialsAccount) else {
            return nil
        }
        guard let parsed = try? JSONDecoder().decode(MiCredentials.self, from: data) else {
            return nil
        }
        // 与参考一致：缺少核心字段视为未登录。
        guard !parsed.userId.isEmpty, !parsed.ssecurity.isEmpty, !parsed.serviceToken.isEmpty else {
            return nil
        }
        var creds = parsed
        creds.region = normalizeMiRegion(parsed.region)
        creds.passToken = parsed.passToken
        creds.deviceId = parsed.deviceId
        return creds
    }

    func saveCredentials(_ creds: MiCredentials, persistStableDeviceId: Bool) throws {
        // 先写凭据再写 deviceId：凭据写入失败时不改变稳定 deviceId（事务式）。
        guard let data = try? JSONEncoder().encode(creds) else {
            throw MetricStoreError.jsonEncodingFailed
        }
        guard case .success = client.write(
            data, service: Self.service, account: Self.credentialsAccount, accessible: Self.accessible
        ) else {
            throw CredentialStoreError.keychainWriteFailed
        }
        if persistStableDeviceId && !creds.deviceId.isEmpty {
            guard case .success = client.write(
                Data(creds.deviceId.utf8),
                service: Self.service, account: Self.deviceIdAccount, accessible: Self.accessible
            ) else {
                throw CredentialStoreError.keychainWriteFailed
            }
        }
    }

    func clearCredentials() {
        client.delete(service: Self.service, account: Self.credentialsAccount)
    }

    func getStableDeviceId() -> String? {
        guard case .success(let data) = client.read(service: Self.service, account: Self.deviceIdAccount),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func clearStableDeviceId() {
        client.delete(service: Self.service, account: Self.deviceIdAccount)
    }
}

enum CredentialStoreError: Error, LocalizedError {
    case keychainWriteFailed
    var errorDescription: String? {
        switch self {
        case .keychainWriteFailed: return "无法写入安全存储"
        }
    }
}

/// 内存凭据库（测试 / 预览用）；支持 `failNextSave` 注入写失败以验证回滚路径。
final class InMemoryCredentialStore: CredentialStoring {
    private var creds: MiCredentials?
    private var deviceId: String?

    /// 为 true 时下一次 `saveCredentials` 抛错，并自动复位（单次失败注入）。
    var failNextSave: Bool = false
    /// 持久化写失败的替代注入（优先级高于 `failNextSave`）；nil 表示不失败。
    var saveError: Error?

    init(creds: MiCredentials? = nil, deviceId: String? = nil) {
        self.creds = creds
        self.deviceId = deviceId
    }

    func loadCredentials() -> MiCredentials? {
        creds
    }

    func saveCredentials(_ creds: MiCredentials, persistStableDeviceId: Bool) throws {
        if let saveError = saveError {
            throw saveError
        }
        if failNextSave {
            failNextSave = false
            throw CredentialStoreError.keychainWriteFailed
        }
        self.creds = creds
        if persistStableDeviceId && !creds.deviceId.isEmpty {
            self.deviceId = creds.deviceId
        }
    }

    func clearCredentials() {
        creds = nil
    }

    func getStableDeviceId() -> String? {
        deviceId
    }

    func clearStableDeviceId() {
        deviceId = nil
    }
}
