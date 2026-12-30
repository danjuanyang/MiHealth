import Foundation
import Combine

/// 设置页视图模型：用户档案、小米账号状态、同步状态、通知 / HealthKit / 天气位置等偏好。
@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var profile: UserProfileSettings = .defaultProfile
    @Published var miConnected: Bool = false
    @Published var miUserId: String? = nil
    @Published var miRegion: String = ""
    @Published var syncStatus: SyncStatusInfo = .empty
    @Published var syncState: SyncState = SyncState()
    @Published var syncing: Bool = false
    @Published var lastSyncError: String? = nil
    @Published var notificationsEnabled: Bool = false
    @Published var healthKitEnabled: Bool = false
    @Published var healthKitAuthorized: Bool = false
    @Published var healthDataAvailable: Bool = true

    // MARK: - 刷新

    /// 从容器读取全部设置与状态（视图 `.task` / 操作后调用）。
    func refresh(container: AppContainer) async {
        refreshState(container: container)
    }

    /// 同步刷新（不涉及异步系统请求）。
    func refreshState(container: AppContainer) {
        profile = container.store.getUserProfile()
        let creds = container.credentials.loadCredentials()
        miConnected = creds != nil
        miUserId = creds?.userId
        miRegion = creds?.region ?? ""
        syncStatus = container.syncManager.status
        syncState = container.syncManager.syncState
        lastSyncError = container.syncManager.status.lastSyncError
        notificationsEnabled = container.notifications.isEnabled
        healthKitEnabled = container.healthKit.isEnabled
        healthDataAvailable = container.healthKit.isHealthDataAvailable
        healthKitAuthorized = container.healthKit.isAuthorized
    }

    // MARK: - 个人资料

    /// 保存部分档案更新：越界字段由 `MetricStore.saveUserProfile` 归一化回退并回显。
    /// 返回是否保存成功；成功时递增 `dataVersion` 触发分析缓存失效与界面刷新。
    @discardableResult
    func saveProfile(_ patch: UserProfilePatch, container: AppContainer) async -> Bool {
        do {
            let saved = try container.store.saveUserProfile(patch)
            profile = saved
            container.syncManager.bumpDataVersion()
            return true
        } catch {
            profile = container.store.getUserProfile()
            return false
        }
    }

    // MARK: - 集成开关

    func setNotificationsEnabled(_ enabled: Bool, container: AppContainer) async {
        container.notifications.isEnabled = enabled
        notificationsEnabled = enabled
        if enabled {
            await container.notifications.requestAuthorizationIfNeeded()
        }
    }

    func setHealthKitEnabled(_ enabled: Bool, container: AppContainer) async {
        container.healthKit.isEnabled = enabled
        healthKitEnabled = enabled
        if enabled {
            await container.healthKit.requestAuthorizationIfNeeded()
        }
        healthDataAvailable = container.healthKit.isHealthDataAvailable
        healthKitAuthorized = container.healthKit.isAuthorized
    }

    // MARK: - 同步与账号

    func syncNow(container: AppContainer) async {
        guard !syncing else { return }
        syncing = true
        syncState = SyncState(syncing: true, phase: .manual, days: nil)
        defer { syncing = false }
        await container.syncManager.syncNow()
        refreshState(container: container)
    }

    /// 退出登录：`SyncManager.logout()` 清除凭据并清空健康指标、重置同步状态（保留稳定 deviceId）。
    func logout(container: AppContainer) {
        container.syncManager.logout()
        refreshState(container: container)
    }

    /// 清空全部数据（含账号）：登出并清除稳定 deviceId。
    func clearAllData(container: AppContainer) {
        container.syncManager.logout()
        container.credentials.clearStableDeviceId()
        refreshState(container: container)
    }

    // MARK: - 数据清理

    /// 清空本地健康指标并重置同步游标（保留个人资料与登录凭据），下次同步会重新拉取历史数据。
    /// 返回是否清理成功。
    @discardableResult
    func clearHealthMetrics(container: AppContainer) -> Bool {
        do {
            try container.syncManager.clearHealthMetricsAndResetCursor()
            return true
        } catch {
            return false
        }
    }

    // MARK: - 错误映射

    /// 将登录 / 网络错误映射为中文提示（不拼接可能含敏感信息的原始服务端文本）。
    nonisolated static func mapErrorMessage(for error: Error) -> String {
        if let auth = error as? MiAuthError {
            switch auth {
            case .api(let code, let message):
                // 登录换凭据阶段抛出的诊断信息（如「failed at step STS(auth/end): missing
                // serviceToken」）是本地构造的安全文案，透出以帮助定位；不含服务端原始敏感文本。
                if message.hasPrefix("OTP verified, but final login failed at step ") {
                    return "验证码已通过，但登录换取凭据失败：\(message)（错误码 \(code)）"
                }
                return "小米服务返回错误（错误码 \(code)），请稍后重试"
            case .expired:
                return "登录已过期，请重新登录小米账号"
            case .network:
                return "网络连接失败，请检查网络"
            case .cancelled:
                return "已取消"
            }
        }
        if error is URLError {
            return "网络连接失败，请检查网络"
        }
        return "操作失败，请稍后重试"
    }

    nonisolated func errorMessage(for error: Error) -> String {
        Self.mapErrorMessage(for: error)
    }

    // MARK: - 展示文案

    nonisolated static func regionDisplayName(_ region: String) -> String {
        let trimmed = region.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "未知" }
        switch normalizeMiRegion(trimmed) {
        case "cn": return "中国大陆"
        case "sg": return "新加坡"
        case "us": return "美国"
        case "de": return "德国"
        case "ru": return "俄罗斯"
        case "i2": return "印度"
        default: return trimmed
        }
    }

    nonisolated static func syncStatusLabel(_ kind: SyncStatusKind) -> String {
        switch kind {
        case .idle: return "空闲"
        case .syncing: return "同步中"
        case .ok: return "正常"
        case .error: return "失败"
        }
    }

    /// 同步阶段中文描述（含天数，如「回填 60 天」）；非同步中返回 nil。
    nonisolated static func syncPhaseDescription(_ state: SyncState) -> String? {
        guard state.syncing, let phase = state.phase else { return nil }
        switch phase {
        case .quick:
            if let days = state.days { return "快速同步 \(days) 天" }
            return "快速同步"
        case .backfill:
            if let days = state.days { return "回填 \(days) 天" }
            return "回填历史数据"
        case .manual:
            return "手动同步"
        case .auto:
            return "自动同步"
        case .background:
            return "后台同步"
        }
    }

    /// 同步按钮文案：同步中显示阶段（如「回填 60 天…」），否则「立即同步」。
    nonisolated static func syncButtonTitle(syncing: Bool, state: SyncState) -> String {
        guard syncing else { return "立即同步" }
        if let phase = syncPhaseDescription(state) {
            return "\(phase)…"
        }
        return "同步中…"
    }

    /// 已登录账号的脱敏展示（`账号 ****1234`）；userId 不足 4 位时整体脱敏。
    nonisolated static func maskedAccount(_ userId: String?) -> String {
        guard let userId = userId, !userId.isEmpty else { return "未登录" }
        if userId.count <= 4 { return "账号 ****" }
        return "账号 ****\(userId.suffix(4))"
    }

    /// 上次同步时间：`YYYY-MM-DD HH:mm`（按容器时区）；nil → "—"。
    nonisolated static func formatDateTime(_ epochSec: Int?, timeZone: String) -> String {
        guard let epochSec = epochSec else { return "—" }
        let day = TimeUtil.formatDateInTz(epochSec, timeZone: timeZone)
        let minutes = TimeUtil.getLocalMinutesOfDay(epochSec, timeZone: timeZone)
        let h = (minutes / 60) % 24
        let m = minutes % 60
        return "\(day) \(String(format: "%02d:%02d", h, m))"
    }

    /// 睡眠需求分钟 → 「X 小时」（如 7.5 小时）。
    nonisolated static func sleepHoursText(_ minutes: Int) -> String {
        let hours = Double(minutes) / 60.0
        if abs(hours - hours.rounded()) < 0.001 {
            return "\(Int(hours.rounded())) 小时"
        }
        return String(format: "%.1f 小时", hours)
    }
}
