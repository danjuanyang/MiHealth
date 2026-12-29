import Foundation
import Combine
import UserNotifications

/// `UNUserNotificationCenter` 的最小可注入封装（测试用 mock 记录调用）。
protocol NotificationCenterClient {
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func add(_ request: UNNotificationRequest) async throws
}

/// 真实通知中心：包装 `UNUserNotificationCenter.current()`。
final class SystemNotificationCenterClient: NotificationCenterClient {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        try await center.requestAuthorization(options: options)
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }
}

/// 本地通知服务：
/// - 同步失败（`lastSyncStatus == .error` 且存在已脱敏错误文本）→ `同步失败`，键 `error|<错误文本哈希>`（不存明文），去重；
/// - 健康异常雷达 `watch`/`alert` → `身体异常提醒`（列出 flagged 信号中文名与级别），键 `health|<date>|<status>`，去重。
/// 错误与健康提醒各自维护独立去重键，交替出现互不覆盖；所有偏好（开关、是否已请求授权、上次通知键）持久化到注入的 `UserDefaults`。
@MainActor
final class NotificationService: ObservableObject {
    static let enabledKey = "mihealth.notifications.enabled"
    static let authRequestedKey = "mihealth.notifications.authRequested"
    /// 同步失败通知去重键（`error|<sha256 前 32 位十六进制>`）。
    static let lastErrorKeyKey = "mihealth.notifications.lastErrorKey"
    /// 健康异常提醒去重键（`health|<date>|<status>`）。
    static let lastHealthKeyKey = "mihealth.notifications.lastHealthKey"

    private let client: NotificationCenterClient
    private let defaults: UserDefaults

    /// 用户设置：是否开启本地通知（默认关闭，由设置页显式开启）。
    var isEnabled: Bool {
        get { isEnabledState }
        set {
            isEnabledState = newValue
            defaults.set(newValue, forKey: Self.enabledKey)
        }
    }

    /// 底层可观察存储（驱动 SwiftUI 刷新）。
    @Published private var isEnabledState: Bool

    /// 上次已发送的同步失败通知去重键（`error|...`）。
    var lastErrorNotifiedKey: String? {
        get { defaults.string(forKey: Self.lastErrorKeyKey) }
        set { Self.setString(newValue, key: Self.lastErrorKeyKey, defaults: defaults) }
    }

    /// 上次已发送的健康异常提醒去重键（`health|...`）。
    var lastHealthNotifiedKey: String? {
        get { defaults.string(forKey: Self.lastHealthKeyKey) }
        set { Self.setString(newValue, key: Self.lastHealthKeyKey, defaults: defaults) }
    }

    private static func setString(_ value: String?, key: String, defaults: UserDefaults) {
        if let value = value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    /// 是否已向系统请求过通知授权（用于避免每次启动重复弹窗）；仅在用户允许后置位，拒绝 / 抛错时保留重试机会。
    private(set) var authorizationRequested: Bool {
        get { defaults.bool(forKey: Self.authRequestedKey) }
        set { defaults.set(newValue, forKey: Self.authRequestedKey) }
    }

    init(
        client: NotificationCenterClient = SystemNotificationCenterClient(),
        defaults: UserDefaults = .standard
    ) {
        self.client = client
        self.defaults = defaults
        self._isEnabledState = Published(initialValue: defaults.bool(forKey: Self.enabledKey))
    }

    /// 若开启且从未成功请求过授权，则请求 `[.alert, .sound, .badge]`；仅当用户授予时记录标志。
    /// 拒绝或请求抛错时不置位，下次开启 / 启动可再次尝试（未授权时发送为 no-op）。
    func requestAuthorizationIfNeeded() async {
        guard isEnabled else { return }
        if authorizationRequested { return }
        do {
            let granted = try await client.requestAuthorization(options: [.alert, .sound, .badge])
            if granted {
                authorizationRequested = true
            }
        } catch {
            // 请求失败静默，不置位以便下次重试。
        }
    }

    /// 错误文本的稳定去重键片段：SHA-256 十六进制前 32 位（不保存 / 不展示明文错误文本）。
    nonisolated static func hashErrorText(_ text: String) -> String {
        String(MiCrypto.bytesToHex(MiCrypto.sha256(text)).prefix(32))
    }

    /// 根据同步结果按需发送本地通知（失败通知 + 健康异常提醒），错误与健康各自按独立键去重。
    func notifyIfNeeded(outcome: SyncOutcome, targetDate: String? = nil) async {
        guard isEnabled else { return }
        let date = targetDate ?? outcome.targetDate ?? TimeUtil.formatDateInTz(
            Int(Date().timeIntervalSince1970), timeZone: TimeZone.current.identifier
        )

        // 1. 同步失败通知（仅与上一次失败通知键比较）
        if outcome.status.lastSyncStatus == .error,
           let errorText = outcome.status.lastSyncError?.trimmingCharacters(in: .whitespacesAndNewlines),
           !errorText.isEmpty {
            let key = "error|\(Self.hashErrorText(errorText))"
            if key != lastErrorNotifiedKey {
                let content = UNMutableNotificationContent()
                content.title = "同步失败"
                content.body = "小米健康数据同步未能完成，请检查网络或重新登录后重试。"
                content.sound = .default
                let sent = await send(content: content, identifier: "mihealth-sync-error")
                if sent { lastErrorNotifiedKey = key }
            }
        }

        // 2. 身体异常提醒（watch / alert；仅与上一次健康提醒键比较）
        if let alert = outcome.newHealthAlert,
           alert.status == .watch || alert.status == .alert {
            let key = "health|\(date)|\(alert.status.rawValue)"
            if key != lastHealthNotifiedKey {
                let content = UNMutableNotificationContent()
                content.title = "身体异常提醒"
                let flagged = alert.signals.filter { $0.severity == .alert || $0.severity == .elevated }
                let details = flagged.map { signal in
                    "\(Self.signalChineseName(signal.key))\(Self.severityChineseName(signal.severity))"
                }
                if details.isEmpty {
                    content.body = "健康雷达检测到需要留意的身体信号，请查看今日总览。"
                } else {
                    content.body = "健康雷达检测到：\(details.joined(separator: "、"))。请留意休息并查看详情。"
                }
                content.sound = .default
                let sent = await send(content: content, identifier: "mihealth-health-alert")
                if sent { lastHealthNotifiedKey = key }
            }
        }
    }

    private func send(content: UNMutableNotificationContent, identifier: String) async -> Bool {
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        do {
            try await client.add(request)
            return true
        } catch {
            return false
        }
    }

    static func signalChineseName(_ key: HealthSignalKey) -> String {
        switch key {
        case .rhr: return "静息心率"
        case .hrv: return "HRV"
        case .spo2: return "夜间血氧"
        case .breathRate: return "呼吸频率"
        }
    }

    static func severityChineseName(_ severity: HealthSignalSeverity) -> String {
        switch severity {
        case .alert: return "警示"
        case .elevated: return "留意"
        case .normal, .noData: return ""
        }
    }
}
