import Foundation
import XCTest
@testable import MiHealth

/// 任务 13：SyncManager 行为测试（内存库 + InMemoryCredentialStore + mock 传输）。
@MainActor
final class SyncManagerTests: XCTestCase {

    private func makeStore() throws -> MetricStore {
        try MetricStore(path: ":memory:")
    }

    private func makeCreds(userId: String, deviceId: String, region: String = "sg") -> MiCredentials {
        MiCredentials(
            userId: userId, ssecurity: MiDataTestSupport.ssecurity, serviceToken: "svc_\(userId)",
            passToken: "pt_\(userId)", deviceId: deviceId, region: region, cUserId: "c_\(userId)"
        )
    }

    nonisolated static func host(_ req: MiHttpRequest) -> String { URL(string: req.url)?.host ?? "" }
    nonisolated static func path(_ req: MiHttpRequest) -> String { URL(string: req.url)?.path ?? "" }

    nonisolated static func resolveSignedNonce(_ req: MiHttpRequest) -> String {
        let form = MiDataTestSupport.parseForm(req.body ?? "")
        return MiCrypto.computeSignedNonce(
            ssecurityBase64: MiDataTestSupport.ssecurity, nonceBase64: form["_nonce"] ?? ""
        )
    }

    nonisolated static func jsonResponse(_ obj: [String: Any], status: Int = 200) -> MiHttpResponse {
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [])
        let json = String(decoding: data, as: UTF8.self)
        return MiHttpResponse(
            status: status, ok: (200..<300).contains(status), headers: [:],
            setCookies: [], text: "\(XIAOMI_JSON_PREFIX)\(json)"
        )
    }

    nonisolated static func encryptedEmpty(_ req: MiHttpRequest, _ signed: String) -> MiHttpResponse {
        let result: [String: Any]
        switch SyncManagerTests.path(req) {
        case "/app/v1/data/get_fitness_data_by_time":
            result = ["data_list": [] as [Any], "has_more": false]
        case "/app/v1/data/get_sport_records_by_time":
            result = ["sport_records": [] as [Any], "has_more": false]
        case "/app/v1/source/get_source_list":
            result = ["list": [] as [Any]]
        default:
            result = ["data_list": [] as [Any]]
        }
        return MiDataTestSupport.encryptedResponse(
            signedNonce: signed, json: ["code": 0, "result": result]
        )
    }

    nonisolated static func successTransport() -> MiDataMockTransport {
        MiDataMockTransport { req in
            let signed = SyncManagerTests.resolveSignedNonce(req)
            return SyncManagerTests.encryptedEmpty(req, signed)
        }
    }

    // MARK: - 1. 切换账号：清库失败时回滚凭据与稳定 deviceId

    func test_switchAccount_order_and_rollback() async throws {
        let store = try makeStore()
        let credsA = makeCreds(userId: "A", deviceId: "dev_A")
        let credsB = makeCreds(userId: "B", deviceId: "dev_B")
        let credsStore = InMemoryCredentialStore(creds: credsA, deviceId: "dev_A")
        try store.setLastMiUserId("A")
        try store.saveSyncStatus(.empty)

        let manager = SyncManager(
            store: store, credentials: credsStore, transport: Self.successTransport(), timeZone: { "Asia/Taipei" }
        )
        // 让 clearLocalData 抛错模拟清理失败。
        struct ClearFailed: Error {}
        manager.onBeforeClearForTest = { throw ClearFailed() }

        do {
            _ = try await manager.completeLogin(credsB)
            XCTFail("expected clear failure")
        } catch is ClearFailed {
            // 预期错误
        }

        // 凭据回滚为旧账号 A，stableDeviceId 保留 A。
        XCTAssertEqual(credsStore.loadCredentials()?.userId, "A")
        XCTAssertEqual(credsStore.loadCredentials()?.deviceId, "dev_A")
        XCTAssertEqual(credsStore.getStableDeviceId(), "dev_A")
        // lastMiUserId 未变；未触发同步。
        XCTAssertEqual(try store.getLastMiUserId(), "A")
        XCTAssertFalse(manager.isSyncing)
        // 回滚后状态未被标记为过期/错误。
        XCTAssertNotEqual(manager.status.authExpired, true)
    }

    // MARK: - 2. 切换账号成功：清空稳定 deviceId、清库、重置游标并触发初始同步

    func test_switchAccount_clears_stable_device_id() async throws {
        let store = try makeStore()
        let credsA = makeCreds(userId: "A", deviceId: "dev_A")
        let credsB = makeCreds(userId: "B", deviceId: "dev_B")
        let credsStore = InMemoryCredentialStore(creds: credsA, deviceId: "dev_A")
        try store.setLastMiUserId("A")
        try store.saveSyncStatus(.empty)

        let transport = Self.successTransport()
        let manager = SyncManager(
            store: store, credentials: credsStore, transport: transport, timeZone: { "Asia/Taipei" }
        )
        let saved = try await manager.completeLogin(credsB)
        XCTAssertEqual(saved.userId, "B")
        XCTAssertEqual(saved.deviceId, "dev_B")
        XCTAssertEqual(saved.region, "sg")

        XCTAssertEqual(credsStore.loadCredentials()?.userId, "B")
        XCTAssertNil(credsStore.getStableDeviceId())
        XCTAssertEqual(try store.getLastMiUserId(), "B")

        await manager.awaitInitialSync()

        // 新账号首次同步：先 quick(3天) 再 backfill(60天)，完成后 lastSyncAt 非空、状态 ok。
        let status = try store.getSyncStatus()
        XCTAssertNotNil(status.lastSyncAt)
        XCTAssertEqual(status.lastSyncStatus, .ok)
        XCTAssertEqual(status.authExpired, false)
        XCTAssertEqual(manager.status, status)
        XCTAssertGreaterThanOrEqual(manager.dataVersion, 2)
        // 初始同步期间两次数据请求（quick + backfill）：全量同步各发起一次 heart_rate 请求。
        let hrRequests = transport.requests.filter {
            SyncManagerTests.path($0) == "/app/v1/data/get_fitness_data_by_time"
                && MiDataTestSupport.decryptPayload($0)["key"] as? String == "heart_rate"
        }
        XCTAssertGreaterThanOrEqual(hrRequests.count, 2)
    }

    // MARK: - 3. 非 critical 流部分失败：继续落库、status=ok、不推进游标、累加失败计数

    func test_partial_stream_failure_keeps_going() async throws {
        let store = try makeStore()
        let creds = makeCreds(userId: "A", deviceId: "dev_A")
        let credsStore = InMemoryCredentialStore(creds: creds, deviceId: "dev_A")
        try store.setLastMiUserId("A")
        try store.saveSyncStatus(.empty)

        let transport = MiDataMockTransport { req in
            let signed = SyncManagerTests.resolveSignedNonce(req)
            let payload = MiDataTestSupport.decryptPayload(req)
            // spo2（非 critical）失败；其它流返回空。
            if SyncManagerTests.path(req) == "/app/v1/data/get_fitness_data_by_time",
               payload["key"] as? String == "spo2" {
                return MiHttpResponse(status: 400, ok: false, headers: [:], setCookies: [], text: "bad spo2")
            }
            return SyncManagerTests.encryptedEmpty(req, signed)
        }
        let manager = SyncManager(store: store, credentials: credsStore, transport: transport, timeZone: { "Asia/Taipei" })

        var outcomes: [SyncOutcome] = []
        manager.onSyncFinished = { outcomes.append($0) }

        let counts = await manager.sync(phase: .manual, days: 7)
        XCTAssertEqual(counts, .zero)

        let status = try store.getSyncStatus()
        XCTAssertEqual(status.lastSyncStatus, .ok)
        // 部分失败：不推进增量游标，失败计数 +1（与参考一致）。
        XCTAssertNil(status.lastSyncAt)
        XCTAssertEqual(status.consecutiveFailures, 1)
        XCTAssertNil(status.lastSyncError)
        XCTAssertNotNil(status.lastAttemptAt)
        XCTAssertEqual(status.lastCounts, .zero)
        XCTAssertEqual(manager.status, status)
        XCTAssertEqual(manager.dataVersion, 1)
        XCTAssertEqual(outcomes.count, 1)
        XCTAssertEqual(outcomes.first?.status.lastSyncStatus, .ok)
        XCTAssertEqual(outcomes.first?.counts, .zero)
        XCTAssertFalse(outcomes.first?.credentialsUpdated ?? true)
        XCTAssertNotNil(outcomes.first?.batch)
        XCTAssertEqual(outcomes.first?.batch?.failedStreams, [
            FailedStream(name: "spo2", error: "Mi cloud HTTP 400: bad spo2"),
        ])
    }

    // MARK: - 4. 凭据过期：refresh 失败 → authExpired、中文脱敏错误、回调通知

    func test_auth_expired_sets_flag_and_notifies() async throws {
        let store = try makeStore()
        let creds = makeCreds(userId: "A", deviceId: "dev_A")
        let credsStore = InMemoryCredentialStore(creds: creds, deviceId: "dev_A")
        try store.setLastMiUserId("A")
        try store.saveSyncStatus(.empty)

        let transport = MiDataMockTransport { req in
            let h = SyncManagerTests.host(req)
            if h == "account.xiaomi.com" {
                return SyncManagerTests.jsonResponse(["code": -1, "desc": "session rejected"])
            }
            // 所有健康云数据请求 401。
            return MiHttpResponse(status: 401, ok: false, headers: [:], setCookies: [], text: "unauthorized")
        }
        let manager = SyncManager(store: store, credentials: credsStore, transport: transport, timeZone: { "Asia/Taipei" })

        var outcomes: [SyncOutcome] = []
        manager.onSyncFinished = { outcomes.append($0) }

        let counts = await manager.sync(phase: .manual, days: 7)
        XCTAssertEqual(counts, .zero)

        let status = try store.getSyncStatus()
        XCTAssertEqual(status.lastSyncStatus, .error)
        XCTAssertTrue(status.authExpired)
        XCTAssertEqual(status.consecutiveFailures, 1)
        XCTAssertEqual(status.lastSyncError, "登录已过期，请重新登录小米账号")
        XCTAssertNotNil(status.lastAttemptAt)
        XCTAssertEqual(manager.status, status)

        let outcome = try XCTUnwrap(outcomes.last)
        XCTAssertEqual(outcome.status.lastSyncStatus, .error)
        XCTAssertEqual(outcome.counts, .zero)
        XCTAssertNil(outcome.newHealthAlert)
        XCTAssertNil(outcome.batch)
        // 错误文本不含任何 token / 凭据。
        let errorText = status.lastSyncError ?? ""
        for secret in ["svc_A", "pt_A", MiDataTestSupport.ssecurity, "c_A"] {
            XCTAssertFalse(errorText.contains(secret), "error leaked secret: \(secret)")
        }
        // 错误标准：credentials 未被清除。
        XCTAssertEqual(credsStore.loadCredentials()?.userId, "A")
    }

    func test_generic_failure_error_message_is_sanitized() async throws {
        let store = try makeStore()
        let creds = makeCreds(userId: "A", deviceId: "dev_A")
        let credsStore = InMemoryCredentialStore(creds: creds, deviceId: "dev_A")
        try store.setLastMiUserId("A")
        try store.saveSyncStatus(.empty)

        let transport = MiDataMockTransport { req in
            let signed = SyncManagerTests.resolveSignedNonce(req)
            let payload = MiDataTestSupport.decryptPayload(req)
            // critical heart_rate 失败 → MiSyncError（消息包含 ssecurity 等敏感内容也不应外泄）。
            if SyncManagerTests.path(req) == "/app/v1/data/get_fitness_data_by_time",
               payload["key"] as? String == "heart_rate" {
                return MiHttpResponse(status: 400, ok: false, headers: [:], setCookies: [], text: "bad \(MiDataTestSupport.ssecurity)")
            }
            return SyncManagerTests.encryptedEmpty(req, signed)
        }
        let manager = SyncManager(store: store, credentials: credsStore, transport: transport, timeZone: { "Asia/Taipei" })

        _ = await manager.sync(phase: .manual, days: 7)
        let status = try store.getSyncStatus()
        XCTAssertEqual(status.lastSyncStatus, .error)
        XCTAssertFalse(status.authExpired)
        XCTAssertEqual(status.consecutiveFailures, 1)
        let errorText = status.lastSyncError ?? ""
        XCTAssertFalse(errorText.isEmpty)
        XCTAssertFalse(errorText.contains(MiDataTestSupport.ssecurity))
        XCTAssertFalse(errorText.contains("svc_A"))
        XCTAssertFalse(errorText.contains("pt_A"))
    }

    // MARK: - 5. 计划同步：间隔、退避与最小间隔

    func test_scheduled_sync_due_respects_interval_and_backoff() async throws {
        let store = try makeStore()
        let creds = makeCreds(userId: "A", deviceId: "dev_A")
        let credsStore = InMemoryCredentialStore(creds: creds, deviceId: "dev_A")
        try store.setLastMiUserId("A")
        try store.saveSyncProfile(intervalMinutes: 60)

        let transport = Self.successTransport()
        let manager = SyncManager(store: store, credentials: credsStore, transport: transport, timeZone: { "Asia/Taipei" })
        let now = Int(Date().timeIntervalSince1970)

        // 间隔未到：10 分钟前成功（interval 60min，minGap 5min）→ 不到期。
        var s = SyncStatusInfo.empty
        s.lastSyncAt = now - 10 * 60
        s.lastAttemptAt = now - 10 * 60
        s.lastSyncStatus = .ok
        try store.saveSyncStatus(s)
        manager.recoverOnLaunch()
        let before = transport.requests.count
        let notDue = await manager.scheduledSyncIfDue(nowSec: now)
        XCTAssertFalse(notDue)
        XCTAssertEqual(transport.requests.count, before, "未到期不应发起同步")

        // 失败退避：70 分钟前成功、1 分钟前第 1 次失败（退避 5 分钟）→ 不到期。
        s.lastSyncAt = now - 70 * 60
        s.lastAttemptAt = now - 60
        s.lastSyncStatus = .error
        s.consecutiveFailures = 1
        s.lastSyncError = "网络连接失败，请检查网络后重试"
        try store.saveSyncStatus(s)
        manager.recoverOnLaunch()
        let backedOff = await manager.scheduledSyncIfDue(nowSec: now)
        XCTAssertFalse(backedOff)

        // 失败已超过 5 分钟退避 → 到期，执行 auto 同步并返回 true。
        s.lastAttemptAt = now - 6 * 60
        try store.saveSyncStatus(s)
        manager.recoverOnLaunch()
        let due = await manager.scheduledSyncIfDue(nowSec: now)
        XCTAssertTrue(due)
        let after = try store.getSyncStatus()
        XCTAssertEqual(after.lastSyncStatus, .ok)
        let attemptAt = after.lastAttemptAt ?? 0
        XCTAssertLessThanOrEqual(abs(attemptAt - now), 5)
        XCTAssertEqual(after.authExpired, false)
        XCTAssertNotNil(after.lastSyncAt)
        XCTAssertGreaterThan(transport.requests.count, before)

        // 刚成功：未到期。
        let afterNow = Int(Date().timeIntervalSince1970)
        let notDueAgain = await manager.scheduledSyncIfDue(nowSec: afterNow + 60)
        XCTAssertFalse(notDueAgain)

        // interval = 0（关闭自动同步）→ 永不到期。
        try store.saveSyncProfile(intervalMinutes: 0)
        let disabled = await manager.scheduledSyncIfDue(nowSec: afterNow + 10 * 86_400)
        XCTAssertFalse(disabled)
    }

    func test_scheduled_sync_due_respects_auth_expired_and_no_credentials() async throws {
        let store = try makeStore()
        let credsStore = InMemoryCredentialStore()
        try store.saveSyncProfile(intervalMinutes: 60)
        let manager = SyncManager(
            store: store, credentials: credsStore, transport: Self.successTransport(), timeZone: { "Asia/Taipei" }
        )
        let now = Int(Date().timeIntervalSince1970)
        // 无凭据：不到期。
        let noCredsDue = await manager.scheduledSyncIfDue(nowSec: now + 10 * 86_400)
        XCTAssertFalse(noCredsDue)

        // 有凭据但 authExpired：不到期。
        try credsStore.saveCredentials(makeCreds(userId: "A", deviceId: "dev_A"), persistStableDeviceId: true)
        var s = SyncStatusInfo.empty
        s.authExpired = true
        s.lastSyncStatus = .error
        s.lastAttemptAt = now - 10 * 86_400
        try store.saveSyncStatus(s)
        manager.recoverOnLaunch()
        let expiredDue = await manager.scheduledSyncIfDue(nowSec: now + 10 * 86_400)
        XCTAssertFalse(expiredDue)
    }

    // MARK: - 6. 启动时恢复残留的 syncing 状态

    func test_recover_stale_syncing_on_launch() async throws {
        let store = try makeStore()
        let credsStore = InMemoryCredentialStore(creds: makeCreds(userId: "A", deviceId: "dev_A"), deviceId: "dev_A")

        // 有成功历史：syncing → ok。
        var s = SyncStatusInfo.empty
        s.lastSyncAt = 1_765_000_000
        s.lastSyncStatus = .syncing
        s.lastAttemptAt = 1_765_000_100
        try store.saveSyncStatus(s)

        let manager = SyncManager(
            store: store, credentials: credsStore, transport: Self.successTransport(), timeZone: { "Asia/Taipei" }
        )
        XCTAssertEqual(manager.status.lastSyncStatus, .syncing)
        manager.recoverOnLaunch()
        XCTAssertEqual(manager.status.lastSyncStatus, .ok)
        XCTAssertEqual(try store.getSyncStatus().lastSyncStatus, .ok)
        XCTAssertEqual(try store.getSyncStatus().lastSyncAt, 1_765_000_000)

        // 无成功历史：syncing → idle。
        var s2 = SyncStatusInfo.empty
        s2.lastSyncStatus = .syncing
        try store.saveSyncStatus(s2)
        manager.recoverOnLaunch()
        XCTAssertEqual(manager.status.lastSyncStatus, .idle)
        XCTAssertEqual(try store.getSyncStatus().lastSyncStatus, .idle)
        // authExpired 不被恢复逻辑清除。
        var s3 = SyncStatusInfo.empty
        s3.lastSyncStatus = .error
        s3.authExpired = true
        try store.saveSyncStatus(s3)
        manager.recoverOnLaunch()
        XCTAssertTrue(manager.status.authExpired)
        XCTAssertEqual(manager.status.lastSyncStatus, .error)
    }

    // MARK: - 附加：clearLocalData / logout 重置游标

    func test_clearLocalData_and_logout_reset_cursor_and_credentials() async throws {
        let store = try makeStore()
        let credsStore = InMemoryCredentialStore(creds: makeCreds(userId: "A", deviceId: "dev_A"), deviceId: "dev_A")
        try store.setLastMiUserId("A")
        var s = SyncStatusInfo.empty
        s.lastSyncAt = 1_765_000_000
        s.lastSyncStatus = .ok
        s.authExpired = true
        try store.saveSyncStatus(s)

        let manager = SyncManager(
            store: store, credentials: credsStore, transport: Self.successTransport(), timeZone: { "Asia/Taipei" }
        )
        manager.recoverOnLaunch()
        let v0 = manager.dataVersion
        try await manager.clearLocalData()
        XCTAssertEqual(manager.dataVersion, v0 + 1)
        XCTAssertEqual(try store.getSyncStatus(), .empty)
        XCTAssertNil(try store.getLastMiUserId())
        XCTAssertEqual(manager.status, .empty)
        // 不清凭据。
        XCTAssertEqual(credsStore.loadCredentials()?.userId, "A")

        // 重新写入状态后 logout：清凭据 + 清库 + 重置状态。
        try store.saveSyncStatus(s)
        try store.setLastMiUserId("A")
        manager.recoverOnLaunch()
        manager.logout()
        XCTAssertNil(credsStore.loadCredentials())
        XCTAssertNil(credsStore.getStableDeviceId())
        XCTAssertEqual(try store.getSyncStatus(), .empty)
        XCTAssertNil(try store.getLastMiUserId())
        XCTAssertEqual(manager.status, .empty)
    }

    // MARK: - 附加：成功同步（增量游标被回写 lastSyncAt）

    func test_successful_sync_updates_status_and_incremental_uses_since() async throws {
        let store = try makeStore()
        let creds = makeCreds(userId: "A", deviceId: "dev_A")
        let credsStore = InMemoryCredentialStore(creds: creds, deviceId: "dev_A")
        try store.setLastMiUserId("A")
        let now = Int(Date().timeIntervalSince1970)
        var s = SyncStatusInfo.empty
        s.lastSyncAt = now - 3600
        s.lastAttemptAt = now - 3600
        s.lastSyncStatus = .ok
        s.deviceModel = "miwear.watch.q66gln"
        try store.saveSyncStatus(s)

        let transport = MiDataMockTransport { req in
            let signed = SyncManagerTests.resolveSignedNonce(req)
            return SyncManagerTests.encryptedEmpty(req, signed)
        }
        let manager = SyncManager(store: store, credentials: credsStore, transport: transport, timeZone: { "Asia/Taipei" })
        var outcomes: [SyncOutcome] = []
        manager.onSyncFinished = { outcomes.append($0) }

        let counts = await manager.sync(phase: .auto, days: 7)
        XCTAssertEqual(counts, .zero)

        let status = try store.getSyncStatus()
        XCTAssertEqual(status.lastSyncStatus, .ok)
        XCTAssertGreaterThanOrEqual(status.lastSyncAt ?? 0, now)
        XCTAssertEqual(status.deviceModel, "miwear.watch.q66gln")
        XCTAssertEqual(status.consecutiveFailures, 0)
        XCTAssertEqual(status.lastCounts, .zero)
        XCTAssertEqual(manager.dataVersion, 1)
        XCTAssertEqual(outcomes.count, 1)
        XCTAssertNotNil(outcomes.first?.targetDate)

        // 增量同步：sinceSec 使用上次 lastSyncAt，且已知 deviceModel 时跳过 get_source_list。
        XCTAssertFalse(transport.requests.contains { SyncManagerTests.path($0) == "/app/v1/source/get_source_list" })
        let hrReq = try XCTUnwrap(transport.requests.first {
            SyncManagerTests.path($0) == "/app/v1/data/get_fitness_data_by_time"
                && MiDataTestSupport.decryptPayload($0)["key"] as? String == "heart_rate"
        })
        let hrStart = MiDataTestSupport.decryptPayload(hrReq)["start_time"] as? Int
        XCTAssertEqual(hrStart, (now - 3600) - 6 * 3600)
    }
}

// MARK: - 测试辅助

private extension MetricStore {
    /// 仅设置同步间隔（其余字段取档案默认值）。
    func saveSyncProfile(intervalMinutes: Int) throws {
        var patch = UserProfilePatch()
        patch.syncIntervalMinutes = intervalMinutes
        _ = try saveUserProfile(patch)
    }
}
