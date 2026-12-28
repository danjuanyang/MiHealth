import Foundation
import XCTest
@testable import MiHealth

final class SyncPolicyTests: XCTestCase {
    private let now = 1_765_000_000

    // MARK: 间隔未到 / 优先级

    func test_notDueBeforeInterval() {
        // 10 分钟前成功、60 分钟间隔 + 6 分钟前失败的手动同步：必须先等间隔，不能按退避放行。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60,
            lastSyncAt: now - 10 * 60,
            lastAttemptAt: now - 6 * 60,
            lastSyncStatus: .error,
            consecutiveFailures: 1,
            authExpired: false,
            nowSec: now
        ))
    }

    func test_intervalExpiredAndNotFailed_isDue() {
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60,
            lastSyncAt: now - 70 * 60,
            lastAttemptAt: now - 70 * 60,
            lastSyncStatus: .ok,
            consecutiveFailures: 0,
            authExpired: false,
            nowSec: now
        ))
    }

    func test_intervalZero_notDue() {
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 0,
            lastSyncAt: nil,
            lastAttemptAt: nil,
            lastSyncStatus: .idle,
            consecutiveFailures: 0,
            authExpired: false,
            nowSec: now
        ))
    }

    func test_authExpired_notDue() {
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60,
            lastSyncAt: now - 1000 * 60,
            lastAttemptAt: now - 1000 * 60,
            lastSyncStatus: .error,
            consecutiveFailures: 3,
            authExpired: true,
            nowSec: now
        ))
    }

    // MARK: 失败退避

    func test_backoffSchedule() {
        XCTAssertEqual(SyncPolicy.syncFailureBackoffSec, [300, 900, 3600])
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(1), 300)
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(2), 900)
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(3), 3600)
        // 夹取边界：<=0 取首项，超过末尾取末项。
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(0), 300)
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(-5), 300)
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(10), 3600)
    }

    func test_failureBackoff_firstSecondThird() {
        let lastSync = now - 70 * 60
        // 第 1 次失败：2 分钟前 → 等 5 分钟，未到期；6 分钟前 → 到期。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: lastSync, lastAttemptAt: now - 2 * 60,
            lastSyncStatus: .error, consecutiveFailures: 1, authExpired: false, nowSec: now
        ))
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: lastSync, lastAttemptAt: now - 6 * 60,
            lastSyncStatus: .error, consecutiveFailures: 1, authExpired: false, nowSec: now
        ))
        // 第 2 次失败：10 分钟前 → 需退避 15 分钟，未到期；16 分钟前 → 到期。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: lastSync, lastAttemptAt: now - 10 * 60,
            lastSyncStatus: .error, consecutiveFailures: 2, authExpired: false, nowSec: now
        ))
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: lastSync, lastAttemptAt: now - 16 * 60,
            lastSyncStatus: .error, consecutiveFailures: 2, authExpired: false, nowSec: now
        ))
        // 第 3 次失败：30 分钟前 → 需退避 60 分钟，未到期；61 分钟前 → 到期。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: lastSync, lastAttemptAt: now - 30 * 60,
            lastSyncStatus: .error, consecutiveFailures: 3, authExpired: false, nowSec: now
        ))
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: lastSync, lastAttemptAt: now - 61 * 60,
            lastSyncStatus: .error, consecutiveFailures: 3, authExpired: false, nowSec: now
        ))
        // 第 4+ 次失败沿用 60 分钟退避上限。
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(4), 3600)
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: lastSync, lastAttemptAt: now - 59 * 60,
            lastSyncStatus: .error, consecutiveFailures: 5, authExpired: false, nowSec: now
        ))
    }

    func test_failureBackoff_appliesWhenAttemptNewerEvenIfStatusNotError() {
        // consecutiveFailures > 0 且 lastAttemptAt > lastSyncAt 时同样应用退避。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: now - 70 * 60, lastAttemptAt: now - 60,
            lastSyncStatus: .ok, consecutiveFailures: 1, authExpired: false, nowSec: now
        ))
    }

    // MARK: 无 lastSyncAt 初始间隔

    func test_noLastSyncAt_initialFiveMinuteGap() {
        // 从未同步、2 分钟前崩溃过尝试：遵守 5 分钟初始重试间隔 → 未到期。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: nil, lastAttemptAt: now - 2 * 60,
            lastSyncStatus: .idle, consecutiveFailures: 0, authExpired: false, nowSec: now
        ))
        // 6 分钟前尝试 → 到期。
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: nil, lastAttemptAt: now - 6 * 60,
            lastSyncStatus: .idle, consecutiveFailures: 0, authExpired: false, nowSec: now
        ))
        // 从未同步也从未尝试 → 到期。
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 60, lastSyncAt: nil, lastAttemptAt: nil,
            lastSyncStatus: .idle, consecutiveFailures: 0, authExpired: false, nowSec: now
        ))
        // 1 分钟间隔（intervalSec=60，小于 5 分钟初始间隔）且从未同步、4 分钟前尝试：仍受初始间隔约束。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 1, lastSyncAt: nil, lastAttemptAt: now - 4 * 60,
            lastSyncStatus: .idle, consecutiveFailures: 0, authExpired: false, nowSec: now
        ))
    }

    func test_minGapSec_respected() {
        // 间隔 1 分钟但 minGapSec = 300：10 分钟前成功也满足 300s 最小间隔 → 到期。
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 1, lastSyncAt: now - 600, lastAttemptAt: now - 600,
            lastSyncStatus: .ok, consecutiveFailures: 0, authExpired: false,
            nowSec: now, minGapSec: 300
        ))
        // 5 分钟前成功、minGapSec = 600：未到最小间隔 → 未到期。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 1, lastSyncAt: now - 300, lastAttemptAt: now - 300,
            lastSyncStatus: .ok, consecutiveFailures: 0, authExpired: false,
            nowSec: now, minGapSec: 600
        ))
        // 失败退避同样受 minGapSec 下限约束（第 1 次退避 300s 提升为 600s）。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(
            intervalMinutes: 1, lastSyncAt: now - 1000, lastAttemptAt: now - 400,
            lastSyncStatus: .error, consecutiveFailures: 1, authExpired: false,
            nowSec: now, minGapSec: 600
        ))
    }

    // MARK: stale syncing 恢复

    func test_recoverStaleSyncStatus() {
        var stale = SyncStatusInfo.empty
        stale.lastSyncStatus = .syncing
        stale.lastSyncAt = now - 100
        let recovered = SyncPolicy.recoverStaleSyncStatus(stale)
        XCTAssertEqual(recovered.lastSyncStatus, .ok)
        XCTAssertEqual(recovered.lastSyncAt, now - 100)

        var neverSynced = SyncStatusInfo.empty
        neverSynced.lastSyncStatus = .syncing
        let recoveredIdle = SyncPolicy.recoverStaleSyncStatus(neverSynced)
        XCTAssertEqual(recoveredIdle.lastSyncStatus, .idle)

        // 非 syncing 状态原样返回。
        var okStatus = SyncStatusInfo.empty
        okStatus.lastSyncStatus = .ok
        okStatus.lastSyncAt = now
        XCTAssertEqual(SyncPolicy.recoverStaleSyncStatus(okStatus), okStatus)

        var errStatus = SyncStatusInfo.empty
        errStatus.lastSyncStatus = .error
        errStatus.consecutiveFailures = 2
        XCTAssertEqual(SyncPolicy.recoverStaleSyncStatus(errStatus), errStatus)
    }

    // MARK: auth 重置

    func test_buildAuthResetSyncStatus_clearsFailures() {
        var prev = SyncStatusInfo.empty
        prev.lastSyncAt = now - 3600
        prev.lastSyncStatus = .error
        prev.lastSyncError = "invalid serviceToken"
        prev.lastAttemptAt = now - 600
        prev.consecutiveFailures = 3
        prev.authExpired = true
        prev.deviceModel = "miwear.watch.q66gln"

        let reset = SyncPolicy.buildAuthResetSyncStatus(prev)
        XCTAssertEqual(reset.lastSyncStatus, .ok)
        XCTAssertNil(reset.lastSyncError)
        XCTAssertFalse(reset.authExpired)
        XCTAssertEqual(reset.consecutiveFailures, 0)
        // 保留其它字段。
        XCTAssertEqual(reset.lastSyncAt, now - 3600)
        XCTAssertEqual(reset.lastAttemptAt, now - 600)
        XCTAssertEqual(reset.deviceModel, "miwear.watch.q66gln")
    }

    func test_buildAuthResetSyncStatus_syncingWithoutSyncAtBecomesIdle() {
        var prev = SyncStatusInfo.empty
        prev.lastSyncStatus = .syncing
        prev.authExpired = true
        prev.consecutiveFailures = 2
        let reset = SyncPolicy.buildAuthResetSyncStatus(prev)
        XCTAssertEqual(reset.lastSyncStatus, .idle)
        XCTAssertFalse(reset.authExpired)
        XCTAssertEqual(reset.consecutiveFailures, 0)

        // 非 error/syncing 状态保持不变（如 idle/ok）。
        var okPrev = SyncStatusInfo.empty
        okPrev.lastSyncAt = now - 100
        okPrev.lastSyncStatus = .ok
        okPrev.authExpired = true
        let okReset = SyncPolicy.buildAuthResetSyncStatus(okPrev)
        XCTAssertEqual(okReset.lastSyncStatus, .ok)
        XCTAssertFalse(okReset.authExpired)
    }
}
