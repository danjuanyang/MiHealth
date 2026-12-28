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
/// - 同步失败（`lastSyncStatus == .error` 且存在已脱敏错误文本）→ `同步失败`，键 `error|<error text>`，去重；
/// - 健康异常雷达 `watch`/`alert` → `身体异常提醒`（列出 flagged 信号中文名与级别），键 `health|<date>|<status>`，去重。
/// 所有偏好（开关、是否已请求授权、上次通知键）持久化到注入的 `UserDefaults`。
@MainActor
final class NotificationService: ObservableObject {
    static let enabledKey = "mihealth.notifications.enabled"
    static let authRequestedKey = "mihealth.notifications.authRequested"
    static let lastNotifiedKeyKey = "mihealth.notifications.lastNotifiedKey"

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

    /// 上次已发送通知的去重键（`error|...` / `health|...`）。
    var lastNotifiedKey: String? {
        get { defaults.string(forKey: Self.lastNotifiedKeyKey) }
        set {
            if let newValue = newValue {
                defaults.set(newValue, forKey: Self.lastNotifiedKeyKey)
            } else {
                defaults.removeObject(forKey: Self.lastNotifiedKeyKey)
            }
        }
    }

    /// 是否已向系统请求过通知授权（用于避免每次启动重复弹窗）。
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

    /// 若开启且从未请求过授权，则请求 `[.alert, .sound, .badge]` 并记录标志（结果忽略，未授权时发送为 no-op）。
    func requestAuthorizationIfNeeded() async {
        guard isEnabled else { return }
        if authorizationRequested { return }
        authorizationRequested = true
        _ = try? await client.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// 根据同步结果按需发送本地通知（失败通知 + 健康异常提醒），同键去重。
    func notifyIfNeeded(outcome: SyncOutcome, targetDate: String? = nil) async {
        guard isEnabled else { return }
        let date = targetDate ?? outcome.targetDate ?? TimeUtil.formatDateInTz(
            Int(Date().timeIntervalSince1970), timeZone: TimeZone.current.identifier
        )

        // 1. 同步失败通知
        if outcome.status.lastSyncStatus == .error,
           let errorText = outcome.status.lastSyncError?.trimmingCharacters(in: .whitespacesAndNewlines),
           !errorText.isEmpty {
            let key = "error|\(errorText.prefix(64))"
            if key != lastNotifiedKey {
                let content = UNMutableNotificationContent()
                content.title = "同步失败"
                content.body = "小米健康数据同步未能完成，请检查网络或重新登录后重试。"
                content.sound = .default
                let sent = await send(content: content, identifier: "mihealth-sync-error")
                if sent { lastNotifiedKey = key }
            }
        }

        // 2. 身体异常提醒（watch / alert）
        if let alert = outcome.newHealthAlert,
           alert.status == .watch || alert.status == .alert {
            let key = "health|\(date)|\(alert.status.rawValue)"
            if key != lastNotifiedKey {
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
                if sent { lastNotifiedKey = key }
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
