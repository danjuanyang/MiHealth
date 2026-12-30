import Foundation
import BackgroundTasks
import XCTest
@testable import MiHealth

/// 后台任务调度器 mock：记录注册与提交的请求，不触碰真实 `BGTaskScheduler`。
final class MockBGTaskScheduler: BGTaskScheduling {
    private(set) var registeredIdentifiers: [String] = []
    private(set) var submittedRequests: [BGTaskRequest] = []
    private(set) var cancelledIdentifiers: [String] = []
    var submitError: Error?

    @discardableResult
    func register(
        forTaskWithIdentifier identifier: String,
        using queue: DispatchQueue?,
        launchHandler: @escaping (BGTask) -> Void
    ) -> Bool {
        registeredIdentifiers.append(identifier)
        return true
    }

    func submit(_ request: BGTaskRequest) throws {
        if let submitError = submitError { throw submitError }
        submittedRequests.append(request)
    }

    func cancel(taskRequestWithIdentifier identifier: String) {
        cancelledIdentifiers.append(identifier)
    }
}

@MainActor
final class BackgroundSyncTests: XCTestCase {
    private func saveSyncProfile(_ store: MetricStore, minutes: Int) throws {
        var patch = UserProfilePatch()
        patch.syncIntervalMinutes = minutes
        _ = try store.saveUserProfile(patch)
    }

    private func makeTransport() -> MiDataMockTransport {
        MiDataMockTransport { req in
            let form = MiDataTestSupport.parseForm(req.body ?? "")
            let signed = MiCrypto.computeSignedNonce(
                ssecurityBase64: MiDataTestSupport.ssecurity, nonceBase64: form["_nonce"] ?? ""
            )
            return MiDataTestSupport.encryptedResponse(
                signedNonce: signed,
                json: ["code": 0, "result": ["data_list": [] as [Any], "has_more": false, "sport_records": [] as [Any], "list": [] as [Any]]]
            )
        }
    }

    private func makeManager(store: MetricStore, credsStore: CredentialStoring) -> SyncManager {
        SyncManager(
            store: store,
            credentials: credsStore,
            transport: makeTransport(),
            timeZone: { "Asia/Taipei" }
        )
    }

    func test_register_is_idempotent_and_uses_identifier() throws {
        let store = try MetricStore(path: ":memory:")
        let manager = makeManager(store: store, credsStore: InMemoryCredentialStore())
        let scheduler = MockBGTaskScheduler()
        let bg = BackgroundSync(syncManager: manager, scheduler: scheduler)
        XCTAssertEqual(BackgroundSync.taskIdentifier, "com.mihealth.app.sync")

        bg.register()
        bg.register()
        XCTAssertEqual(scheduler.registeredIdentifiers, ["com.mihealth.app.sync"])
    }

    func test_scheduleNext_uses_interval_and_handles_zero_and_submit_error() throws {
        let store = try MetricStore(path: ":memory:")
        let manager = makeManager(store: store, credsStore: InMemoryCredentialStore())
        let scheduler = MockBGTaskScheduler()
        let bg = BackgroundSync(syncManager: manager, scheduler: scheduler)

        var patch = UserProfilePatch()
        patch.syncIntervalMinutes = 90
        _ = try store.saveUserProfile(patch)
        let before = Date()
        bg.scheduleNext(earliest: nil)
        XCTAssertEqual(scheduler.submittedRequests.count, 1)
        let request = try XCTUnwrap(scheduler.submittedRequests.first as? BGAppRefreshTaskRequest)
        XCTAssertEqual(request.identifier, "com.mihealth.app.sync")
        let expected = before.addingTimeInterval(90 * 60)
        let earliest = try XCTUnwrap(request.earliestBeginDate)
        XCTAssertEqual(earliest.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 5.0)

        // 显式 earliest 优先。
        let explicit = Date(timeIntervalSince1970: 1_800_000_000)
        bg.scheduleNext(earliest: explicit)
        let second = try XCTUnwrap(scheduler.submittedRequests.last as? BGAppRefreshTaskRequest)
        XCTAssertEqual(second.earliestBeginDate, explicit)

        // interval = 0 → 取消已提交请求，不再提交。
        patch.syncIntervalMinutes = 0
        _ = try store.saveUserProfile(patch)
        let submittedBefore = scheduler.submittedRequests.count
        bg.scheduleNext(earliest: nil)
        XCTAssertEqual(scheduler.submittedRequests.count, submittedBefore)
        XCTAssertEqual(scheduler.cancelledIdentifiers, ["com.mihealth.app.sync"])

        // submit 抛错（模拟器/配额）静默忽略。
        patch.syncIntervalMinutes = 60
        _ = try store.saveUserProfile(patch)
        scheduler.submitError = NSError(domain: BGTaskScheduler.errorDomain, code: 1)
        bg.scheduleNext(earliest: nil)
        XCTAssertEqual(scheduler.submittedRequests.count, submittedBefore)
    }

    func test_performScheduledSync_runs_when_due() async throws {
        let store = try MetricStore(path: ":memory:")
        let creds = MiCredentials(
            userId: "A", ssecurity: MiDataTestSupport.ssecurity, serviceToken: "svc",
            passToken: "pt", deviceId: "dev", region: "sg", cUserId: nil
        )
        let credsStore = InMemoryCredentialStore(creds: creds, deviceId: "dev")
        try saveSyncProfile(store, minutes: 60)
        var old = SyncStatusInfo.empty
        old.lastSyncAt = Int(Date().timeIntervalSince1970) - 2 * 3600
        old.lastAttemptAt = old.lastSyncAt
        old.lastSyncStatus = .ok
        try store.saveSyncStatus(old)

        let manager = makeManager(store: store, credsStore: credsStore)
        let scheduler = MockBGTaskScheduler()
        let bg = BackgroundSync(syncManager: manager, scheduler: scheduler)
        let ok = await bg.performScheduledSync()
        XCTAssertTrue(ok)
        XCTAssertEqual(try store.getSyncStatus().lastSyncStatus, .ok)

        // 刚同步：不再到期。
        let again = await bg.performScheduledSync()
        XCTAssertFalse(again)
    }

    func test_performScheduledSync_not_due_returns_false() async throws {
        let store = try MetricStore(path: ":memory:")
        let credsStore = InMemoryCredentialStore()
        try saveSyncProfile(store, minutes: 60)
        let manager = makeManager(store: store, credsStore: credsStore)
        let bg = BackgroundSync(syncManager: manager, scheduler: MockBGTaskScheduler())
        let ok = await bg.performScheduledSync()
        XCTAssertFalse(ok)
    }

    func test_expiration_reschedulesNextRefresh() throws {
        let store = try MetricStore(path: ":memory:")
        let manager = makeManager(store: store, credsStore: InMemoryCredentialStore())
        let scheduler = MockBGTaskScheduler()
        let bg = BackgroundSync(syncManager: manager, scheduler: scheduler)

        // 默认间隔 60 分钟：过期处理会取消进行中任务并重新提交下一次刷新。
        let baseline = scheduler.submittedRequests.count
        bg.handleExpiration()
        XCTAssertEqual(scheduler.submittedRequests.count, baseline + 1)
        XCTAssertEqual(scheduler.submittedRequests.last?.identifier, BackgroundSync.taskIdentifier)
        let request = try XCTUnwrap(scheduler.submittedRequests.last as? BGAppRefreshTaskRequest)
        let earliest = try XCTUnwrap(request.earliestBeginDate)
        let expected = Date().addingTimeInterval(60 * 60)
        XCTAssertEqual(earliest.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 120.0)
        XCTAssertFalse(manager.isSyncing)

        // 间隔为 0（关闭自动同步）：过期处理取消请求且不新增 submit。
        try saveSyncProfile(store, minutes: 0)
        let submittedBefore = scheduler.submittedRequests.count
        bg.handleExpiration()
        XCTAssertEqual(scheduler.submittedRequests.count, submittedBefore)
        XCTAssertTrue(scheduler.cancelledIdentifiers.contains(BackgroundSync.taskIdentifier))
        XCTAssertFalse(manager.isSyncing)
    }
}
