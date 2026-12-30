import Foundation

/// 同步调度、失败退避与陈旧状态恢复策略，逐行移植参考 `packages/core/src/sync/policy.ts`。
enum SyncPolicy {
    /// 第 1/2/3+ 次连续失败后的退避秒数：5 分钟、15 分钟、60 分钟。
    static let syncFailureBackoffSec: [Int] = [5 * 60, 15 * 60, 60 * 60]
    /// 与参考 `SYNC_FAILURE_BACKOFF_SEC` 同名别称。
    static let SYNC_FAILURE_BACKOFF_SEC: [Int] = syncFailureBackoffSec

    /// 与参考 `computeSyncFailureBackoffSec` 一致：按 `consecutiveFailures` 取下标（1 基，夹取）。
    static func computeSyncFailureBackoffSec(_ consecutiveFailures: Int) -> Int {
        let idx = max(0, min(consecutiveFailures - 1, syncFailureBackoffSec.count - 1))
        return syncFailureBackoffSec[idx]
    }

    /// 判定自动计划同步是否到期：尊重 `intervalMinutes`、`authExpired`、初始崩溃恢复间隔与失败退避。
    static func isScheduledSyncDue(
        intervalMinutes: Int,
        lastSyncAt: Int?,
        lastAttemptAt: Int?,
        lastSyncStatus: SyncStatusKind,
        consecutiveFailures: Int,
        authExpired: Bool,
        nowSec: Int,
        minGapSec: Int = 0
    ) -> Bool {
        if intervalMinutes <= 0 || authExpired { return false }
        let intervalSec = max(minGapSec, intervalMinutes * 60)
        let sinceSuccess: Int
        if let lastSyncAt = lastSyncAt, lastSyncAt > 0 {
            sinceSuccess = nowSec - lastSyncAt
        } else {
            sinceSuccess = Int.max // 等价于 Infinity
        }
        if sinceSuccess < intervalSec { return false }

        let effectiveAttempt = lastAttemptAt ?? lastSyncAt ?? 0
        if consecutiveFailures > 0
            && (lastSyncStatus == .error || effectiveAttempt > (lastSyncAt ?? 0)) {
            let backoffSec = max(minGapSec, computeSyncFailureBackoffSec(consecutiveFailures))
            if effectiveAttempt > 0 && nowSec - effectiveAttempt < backoffSec { return false }
            return true
        }

        if lastSyncAt == nil || lastSyncAt == 0 {
            let initialRetryGap = max(minGapSec, syncFailureBackoffSec[0])
            if effectiveAttempt > 0 && nowSec - effectiveAttempt < initialRetryGap { return false }
            return true
        }

        return true
    }

    /// 重新登录成功后清除 `authExpired` 与瞬时失败标记，避免登录后同步中断导致自动同步永久暂停。
    static func buildAuthResetSyncStatus(_ prev: SyncStatusInfo) -> SyncStatusInfo {
        var next = prev
        if prev.lastSyncStatus == .error || prev.lastSyncStatus == .syncing {
            if let lastSyncAt = prev.lastSyncAt, lastSyncAt > 0 {
                next.lastSyncStatus = .ok
            } else {
                next.lastSyncStatus = .idle
            }
        }
        next.lastSyncError = nil
        next.authExpired = false
        next.consecutiveFailures = 0
        return next
    }

    /// 恢复持久化在磁盘上的 `'syncing'` 状态（进程/App 在同步中被杀）。
    static func recoverStaleSyncStatus(_ prev: SyncStatusInfo) -> SyncStatusInfo {
        if prev.lastSyncStatus != .syncing { return prev }
        var next = prev
        if let lastSyncAt = prev.lastSyncAt, lastSyncAt > 0 {
            next.lastSyncStatus = .ok
        } else {
            next.lastSyncStatus = .idle
        }
        return next
    }
}
