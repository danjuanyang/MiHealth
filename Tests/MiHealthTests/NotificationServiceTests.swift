import Foundation
import UserNotifications
import XCTest
@testable import MiHealth

/// 通知中心 mock：记录授权请求次数与已提交的 `UNNotificationRequest`。
final class MockNotificationCenterClient: NotificationCenterClient, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var authRequests: [UNAuthorizationOptions] = []
    private(set) var addedRequests: [UNNotificationRequest] = []
    var authorizationGranted: Bool = true
    var addError: Error?

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        authRequests.append(options)
        return authorizationGranted
    }

    func add(_ request: UNNotificationRequest) async throws {
        lock.lock(); defer { lock.unlock() }
        if let addError = addError { throw addError }
        addedRequests.append(request)
    }

    func snapshotAdded() -> [UNNotificationRequest] {
        lock.lock(); defer { lock.unlock() }
        return addedRequests
    }
}

@MainActor
final class NotificationServiceTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        let name = "NotificationServiceTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func makeService(
        client: MockNotificationCenterClient,
        defaults: UserDefaults? = nil
    ) -> NotificationService {
        NotificationService(client: client, defaults: defaults ?? makeDefaults())
    }

    private func makeStatus(
        kind: SyncStatusKind = .ok,
        error: String? = nil
    ) -> SyncStatusInfo {
        var s = SyncStatusInfo.empty
        s.lastSyncStatus = kind
        s.lastSyncError = error
        return s
    }

    private func makeHealthAlert(status: HealthMonitorStatus) -> HealthMonitorResult {
        let signals: [HealthMonitorSignal] = [
            HealthMonitorSignal(key: .rhr, severity: .alert, value: 80, baselineMean: 60, zScore: 3.0, delta: 20),
            HealthMonitorSignal(key: .hrv, severity: .elevated, value: 25, baselineMean: 40, zScore: -1.6, delta: -30),
            HealthMonitorSignal(key: .spo2, severity: .normal, value: 97, baselineMean: 97, zScore: 0, delta: 0),
            HealthMonitorSignal(key: .breathRate, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil),
        ]
        return HealthMonitorResult(
            status: status, flaggedCount: 2, signals: signals,
            reasonCodes: status == .normal ? [] : [.rhrHrvStrain], recommendRest: status == .alert
        )
    }

    // MARK: - 开关与授权

    func test_disabled_is_noop() async {
        let client = MockNotificationCenterClient()
        let service = makeService(client: client)
        service.isEnabled = false
        await service.notifyIfNeeded(
            outcome: SyncOutcome(
                counts: .zero,
                status: makeStatus(kind: .error, error: "同步失败，请稍后重试"),
                newHealthAlert: makeHealthAlert(status: .alert),
                credentialsUpdated: false
            ),
            targetDate: "2026-12-29"
        )
        XCTAssertTrue(client.snapshotAdded().isEmpty)
    }

    func test_success_is_noop() async {
        let client = MockNotificationCenterClient()
        let service = makeService(client: client)
        service.isEnabled = true
        await service.notifyIfNeeded(
            outcome: SyncOutcome(
                counts: .zero, status: makeStatus(kind: .ok),
                newHealthAlert: nil, credentialsUpdated: false
            ),
            targetDate: "2026-12-29"
        )
        XCTAssertTrue(client.snapshotAdded().isEmpty)
    }

    func test_requestAuthorizationIfNeeded_onlyOnce() async {
        let client = MockNotificationCenterClient()
        let service = makeService(client: client)
        service.isEnabled = true
        await service.requestAuthorizationIfNeeded()
        await service.requestAuthorizationIfNeeded()
        XCTAssertEqual(client.authRequests.count, 1)
        XCTAssertEqual(client.authRequests.first, UNAuthorizationOptions([.alert, .sound, .badge]))
    }

    func test_requestAuthorization_respectsDisabled() async {
        let client = MockNotificationCenterClient()
        let service = makeService(client: client)
        service.isEnabled = false
        await service.requestAuthorizationIfNeeded()
        XCTAssertTrue(client.authRequests.isEmpty)
    }

    // MARK: - 同步失败通知

    func test_sync_error_notifies_and_dedupes() async {
        let client = MockNotificationCenterClient()
        let service = makeService(client: client)
        service.isEnabled = true
        let outcome = SyncOutcome(
            counts: .zero,
            status: makeStatus(kind: .error, error: "登录已过期，请重新登录小米账号"),
            newHealthAlert: nil, credentialsUpdated: false
        )
        await service.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-29")
        var added = client.snapshotAdded()
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added[0].content.title, "同步失败")
        XCTAssertFalse(added[0].content.body.isEmpty)
        XCTAssertNotNil(added[0].content.sound)
        XCTAssertNil(added[0].trigger)
        XCTAssertEqual(service.lastNotifiedKey, "error|登录已过期，请重新登录小米账号")

        // 相同错误再次通知：去重不重复发送。
        await service.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-30")
        added = client.snapshotAdded()
        XCTAssertEqual(added.count, 1)

        // 错误文本变化：发送新通知。
        let changed = SyncOutcome(
            counts: .zero,
            status: makeStatus(kind: .error, error: "网络连接失败，请检查网络后重试"),
            newHealthAlert: nil, credentialsUpdated: false
        )
        await service.notifyIfNeeded(outcome: changed, targetDate: "2026-12-30")
        added = client.snapshotAdded()
        XCTAssertEqual(added.count, 2)
    }

    func test_last_notified_key_persists_across_instances() async {
        let client = MockNotificationCenterClient()
        let defaults = makeDefaults()
        let service = makeService(client: client, defaults: defaults)
        service.isEnabled = true
        let outcome = SyncOutcome(
            counts: .zero, status: makeStatus(kind: .error, error: "数据同步失败，请稍后重试"),
            newHealthAlert: nil, credentialsUpdated: false
        )
        await service.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-29")
        XCTAssertEqual(client.snapshotAdded().count, 1)

        // 新实例读取同一 UserDefaults：不会重复通知。
        let second = makeService(client: client, defaults: defaults)
        XCTAssertTrue(second.isEnabled)
        await second.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-30")
        XCTAssertEqual(client.snapshotAdded().count, 1)
    }

    // MARK: - 健康异常提醒

    func test_health_watch_notifies_with_signal_names_and_dedupes() async {
        let client = MockNotificationCenterClient()
        let service = makeService(client: client)
        service.isEnabled = true
        let outcome = SyncOutcome(
            counts: .zero, status: makeStatus(kind: .ok),
            newHealthAlert: makeHealthAlert(status: .watch), credentialsUpdated: false
        )
        await service.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-29")
        let added = client.snapshotAdded()
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added[0].content.title, "身体异常提醒")
        XCTAssertTrue(added[0].content.body.contains("静息心率警示"))
        XCTAssertTrue(added[0].content.body.contains("HRV留意"))
        XCTAssertFalse(added[0].content.body.contains("夜间血氧"))
        XCTAssertEqual(service.lastNotifiedKey, "health|2026-12-29|watch")

        // 同日同状态：去重。
        await service.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-29")
        XCTAssertEqual(client.snapshotAdded().count, 1)

        // 次日：再次提醒。
        await service.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-30")
        XCTAssertEqual(client.snapshotAdded().count, 2)
    }

    func test_health_normal_or_calibrating_notifies_not() async {
        let client = MockNotificationCenterClient()
        let service = makeService(client: client)
        service.isEnabled = true
        for status in [HealthMonitorStatus.normal, .calibrating] {
            await service.notifyIfNeeded(
                outcome: SyncOutcome(
                    counts: .zero, status: makeStatus(kind: .ok),
                    newHealthAlert: makeHealthAlert(status: status), credentialsUpdated: false
                ),
                targetDate: "2026-12-29"
            )
        }
        XCTAssertTrue(client.snapshotAdded().isEmpty)
    }

    func test_add_failure_does_not_mark_notified() async {
        let client = MockNotificationCenterClient()
        client.addError = NSError(domain: "test", code: 1)
        let service = makeService(client: client)
        service.isEnabled = true
        let outcome = SyncOutcome(
            counts: .zero, status: makeStatus(kind: .error, error: "同步失败，请稍后重试"),
            newHealthAlert: nil, credentialsUpdated: false
        )
        await service.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-29")
        XCTAssertNil(service.lastNotifiedKey)
        // 下次成功发送。
        client.addError = nil
        await service.notifyIfNeeded(outcome: outcome, targetDate: "2026-12-29")
        XCTAssertEqual(client.snapshotAdded().count, 1)
        XCTAssertEqual(service.lastNotifiedKey, "error|同步失败，请稍后重试")
    }
}
