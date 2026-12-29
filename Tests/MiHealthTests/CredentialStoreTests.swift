import Foundation
import Security
import XCTest
@testable import MiHealth

/// 内存 Keychain mock：模拟 `KeychainClient` 的增删改查语义与错误码。
final class MockKeychainClient: KeychainClient {
    private(set) var storage: [String: Data] = [:]
    private(set) var accessibleValues: [String] = []
    var failWrites: Bool = false
    /// 仅第一次 write 失败（模拟凭据写入失败，不改变 deviceId 键）。
    var failFirstWriteOnly: Bool = false
    /// 仅第二次 write 失败（模拟凭据写入成功、deviceId 写入失败）。
    var failSecondWriteOnly: Bool = false
    /// 指定第几次 write（1 基，按累计计数）失败一次。
    var failOnWriteIndex: Int? = nil
    var failReads: Bool = false
    private(set) var writeCount = 0
    private(set) var deleteCount = 0

    private func key(_ service: String, _ account: String) -> String { "\(service)|\(account)" }

    func read(service: String, account: String) -> KeychainReadResult {
        if failReads { return .failure(-34018) } // errSecMissingEntitlement 模拟
        guard let data = storage[key(service, account)] else { return .notFound }
        return .success(data)
    }

    func write(_ data: Data, service: String, account: String, accessible: String) -> KeychainWriteResult {
        writeCount += 1
        if failWrites { return .failure(-34018) }
        if failFirstWriteOnly {
            failFirstWriteOnly = false
            return .failure(-34018)
        }
        if failSecondWriteOnly && writeCount == 2 {
            failSecondWriteOnly = false
            return .failure(-34018)
        }
        if let idx = failOnWriteIndex, writeCount == idx {
            failOnWriteIndex = nil
            return .failure(-34018)
        }
        accessibleValues.append(accessible)
        storage[key(service, account)] = data
        return .success
    }

    func delete(service: String, account: String) {
        deleteCount += 1
        storage.removeValue(forKey: key(service, account))
    }
}

final class CredentialStoreTests: XCTestCase {
    private func makeCreds(userId: String = "123", deviceId: String = "dev_A") -> MiCredentials {
        MiCredentials(
            userId: userId, ssecurity: "ssec", serviceToken: "svc", passToken: "pt",
            deviceId: deviceId, region: "sg", cUserId: "c_123"
        )
    }

    func test_saveLoadClear_roundTrip() throws {
        let client = MockKeychainClient()
        let store = KeychainCredentialStore(client: client)
        XCTAssertNil(store.loadCredentials())
        XCTAssertNil(store.getStableDeviceId())

        try store.saveCredentials(makeCreds(), persistStableDeviceId: true)
        XCTAssertEqual(store.loadCredentials(), makeCreds())
        XCTAssertEqual(store.getStableDeviceId(), "dev_A")
        // service/account/accessibility 常量符合要求。
        XCTAssertTrue(client.storage.keys.contains("com.mihealth.app|mi_credentials_v1"))
        XCTAssertTrue(client.storage.keys.contains("com.mihealth.app|mi_device_id_v1"))
        XCTAssertEqual(client.accessibleValues, [kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String])

        store.clearCredentials()
        XCTAssertNil(store.loadCredentials())
        XCTAssertEqual(store.getStableDeviceId(), "dev_A")
        store.clearStableDeviceId()
        XCTAssertNil(store.getStableDeviceId())
    }

    func test_persistStableDeviceId_false_keepsPriorDeviceId() throws {
        let client = MockKeychainClient()
        let store = KeychainCredentialStore(client: client)
        try store.saveCredentials(makeCreds(userId: "A", deviceId: "dev_A"), persistStableDeviceId: true)
        try store.saveCredentials(makeCreds(userId: "B", deviceId: "dev_B"), persistStableDeviceId: false)
        XCTAssertEqual(store.loadCredentials()?.userId, "B")
        XCTAssertEqual(store.loadCredentials()?.deviceId, "dev_B")
        XCTAssertEqual(store.getStableDeviceId(), "dev_A")
    }

    func test_writeFailure_throwsAndDoesNotWriteDeviceId() {
        let client = MockKeychainClient()
        let store = KeychainCredentialStore(client: client)
        client.failWrites = true
        XCTAssertThrowsError(try store.saveCredentials(makeCreds(), persistStableDeviceId: true))
        XCTAssertNil(store.getStableDeviceId())

        // 凭据写入成功但 deviceId 写入失败：抛错，凭据保留、deviceId 未写入。
        let client2 = MockKeychainClient()
        let store2 = KeychainCredentialStore(client: client2)
        client2.failSecondWriteOnly = true
        XCTAssertThrowsError(try store2.saveCredentials(makeCreds(), persistStableDeviceId: true))
        XCTAssertEqual(client2.writeCount, 2)
        XCTAssertEqual(store2.loadCredentials()?.userId, "123")
        XCTAssertNil(store2.getStableDeviceId())

        // failOnWriteIndex 等价用法：第 1 次写失败 → 凭据与 deviceId 均未写入。
        let client3 = MockKeychainClient()
        let store3 = KeychainCredentialStore(client: client3)
        client3.failOnWriteIndex = 1
        XCTAssertThrowsError(try store3.saveCredentials(makeCreds(), persistStableDeviceId: true))
        XCTAssertEqual(client3.writeCount, 1)
        XCTAssertNil(store3.loadCredentials())
        XCTAssertNil(store3.getStableDeviceId())
    }

    func test_corruptOrMissing_returnsNil() {
        let client = MockKeychainClient()
        let store = KeychainCredentialStore(client: client)
        // 写入非法 JSON。
        _ = client.write(Data("not-json".utf8), service: KeychainCredentialStore.service,
                         account: KeychainCredentialStore.credentialsAccount,
                         accessible: KeychainCredentialStore.accessible)
        XCTAssertNil(store.loadCredentials())
        // 读取失败也不崩。
        client.failReads = true
        XCTAssertNil(store.loadCredentials())
        XCTAssertNil(store.getStableDeviceId())
    }

    func test_inMemoryCredentialStore_failNextSave() {
        let store = InMemoryCredentialStore()
        let creds = makeCreds()
        XCTAssertNoThrow(try store.saveCredentials(creds, persistStableDeviceId: true))
        XCTAssertEqual(store.loadCredentials(), creds)
        XCTAssertEqual(store.getStableDeviceId(), "dev_A")

        store.failNextSave = true
        XCTAssertThrowsError(try store.saveCredentials(makeCreds(userId: "B", deviceId: "dev_B"), persistStableDeviceId: true))
        // 失败后旧值保持不变；下一次保存恢复正常。
        XCTAssertEqual(store.loadCredentials(), creds)
        XCTAssertEqual(store.getStableDeviceId(), "dev_A")
        XCTAssertNoThrow(try store.saveCredentials(makeCreds(userId: "C", deviceId: "dev_C"), persistStableDeviceId: false))
        XCTAssertEqual(store.loadCredentials()?.userId, "C")
        XCTAssertEqual(store.getStableDeviceId(), "dev_A")
    }
}
