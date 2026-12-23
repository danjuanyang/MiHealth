import Foundation

/// 与原项目 `miclient/auth/challengeStore.ts` 对应。

public enum OtpChannel: String, Sendable, Equatable, Codable {
    case phone
    case email
}

/// 小米身份验证通道标记：`4` 为手机短信，`8` 为邮箱。
public enum OtpFlag: Int, Sendable, Equatable, Codable {
    case phone = 4
    case email = 8
}

public enum LoginChallengeType: String, Sendable, Equatable {
    case otp
    case captcha
}

public struct PendingLoginChallenge: Sendable, Equatable {
    public var type: LoginChallengeType
    public var message: String
    public var challengeId: String
    public var channel: OtpChannel?
    public var availableChannels: [OtpChannel]?
    public var maskedTarget: String?
    public var notificationUrl: String?
    public var captchaImageBase64: String?
    /// 小米要求先解图形验证码才肯下发 OTP（code 87001）时为 true。
    public var otpSendNeedsCaptcha: Bool?

    public init(
        type: LoginChallengeType,
        message: String,
        challengeId: String,
        channel: OtpChannel? = nil,
        availableChannels: [OtpChannel]? = nil,
        maskedTarget: String? = nil,
        notificationUrl: String? = nil,
        captchaImageBase64: String? = nil,
        otpSendNeedsCaptcha: Bool? = nil
    ) {
        self.type = type
        self.message = message
        self.challengeId = challengeId
        self.channel = channel
        self.availableChannels = availableChannels
        self.maskedTarget = maskedTarget
        self.notificationUrl = notificationUrl
        self.captchaImageBase64 = captchaImageBase64
        self.otpSendNeedsCaptcha = otpSendNeedsCaptcha
    }
}

public struct SendOtpOptions: Sendable {
    public var channel: OtpChannel?
    public var captchaCode: String?
    /// 首次登录自动发送时为 true：失败或要求验证码时回退到其它可用通道。
    public var allowChannelFallback: Bool
    /// 归属标识（多账号场景下用于挑战隔离）。
    public var ownerId: String?
    public var store: (any AuthChallengeStore)?

    public init(
        channel: OtpChannel? = nil,
        captchaCode: String? = nil,
        allowChannelFallback: Bool = false,
        ownerId: String? = nil,
        store: (any AuthChallengeStore)? = nil
    ) {
        self.channel = channel
        self.captchaCode = captchaCode
        self.allowChannelFallback = allowChannelFallback
        self.ownerId = ownerId
        self.store = store
    }
}

public struct SendOtpResult: Sendable, Equatable {
    public var channel: OtpChannel
    public var availableChannels: [OtpChannel]
    public var maskedTarget: String
    public var sent: Bool
    public var captchaImageBase64: String?
    public var otpSendNeedsCaptcha: Bool?
    public var message: String?

    public init(
        channel: OtpChannel,
        availableChannels: [OtpChannel],
        maskedTarget: String,
        sent: Bool,
        captchaImageBase64: String? = nil,
        otpSendNeedsCaptcha: Bool? = nil,
        message: String? = nil
    ) {
        self.channel = channel
        self.availableChannels = availableChannels
        self.maskedTarget = maskedTarget
        self.sent = sent
        self.captchaImageBase64 = captchaImageBase64
        self.otpSendNeedsCaptcha = otpSendNeedsCaptcha
        self.message = message
    }
}

public enum PasswordLoginOutcome: Sendable {
    case success(MiCredentials)
    case challenge(PendingLoginChallenge)
}

public struct AuthSessionScopeOptions: Sendable {
    public var ownerId: String?
    public var store: (any AuthChallengeStore)?

    public init(ownerId: String? = nil, store: (any AuthChallengeStore)? = nil) {
        self.ownerId = ownerId
        self.store = store
    }
}

/// `serviceLogin` 返回的签名三元组。
public struct AuthMeta: Sendable, Equatable {
    public var sign: String
    public var qs: String
    public var callback: String

    public init(sign: String, qs: String, callback: String) {
        self.sign = sign
        self.qs = qs
        self.callback = callback
    }
}

/// 一次尚未完成的登录（等待图形验证码或 OTP）。
///
/// 原版是普通对象并在多次异步调用间原地修改（`warmOtpSession` 会回写 `availableFlags`、
/// `sendEmailOtp` 会回写 `otpSendCount` 等），因此这里用引用类型并标记 `@unchecked Sendable`：
/// 一个待定会话在同一时刻只属于一条登录链路，由 `AuthChallengeStore` 负责跨链路隔离。
public final class PendingSession: @unchecked Sendable {
    public var jar: SimpleCookieJar
    public var transport: any MiHttpTransport
    public var email: String
    public var passwordHash: String
    public var deviceId: String
    public var meta: AuthMeta
    public var ownerId: String?
    public var userId: String?
    public var notificationUrl: String?
    public var finalNotificationUrl: String?
    public var identityContext: String?
    public var verifyPageUrl: String?
    public var sessionWarmed: Bool?
    public var availableFlags: [OtpFlag]?
    public var activeFlag: OtpFlag?
    public var sentFlag: OtpFlag?
    public var captchaFlag: OtpFlag?
    public var channelTargets: [OtpFlag: String]?
    public var maskedTarget: String?
    public var ticketSent: Bool?
    public var otpSendCount: Int?
    public var otpCaptchaIck: String?
    public var captchaIck: String?
    public var createdAt: Int64

    public init(
        jar: SimpleCookieJar,
        transport: any MiHttpTransport,
        email: String,
        passwordHash: String,
        deviceId: String,
        meta: AuthMeta,
        ownerId: String? = nil,
        createdAt: Int64
    ) {
        self.jar = jar
        self.transport = transport
        self.email = email
        self.passwordHash = passwordHash
        self.deviceId = deviceId
        self.meta = meta
        self.ownerId = ownerId
        self.createdAt = createdAt
    }
}

public protocol AuthChallengeStore: AnyObject, Sendable {
    var size: Int { get }
    func get(_ challengeId: String) -> PendingSession?
    func set(_ challengeId: String, _ session: PendingSession)
    @discardableResult func delete(_ challengeId: String) -> Bool
    @discardableResult func deleteByOwner(_ ownerId: String) -> Int
    func getOwner(_ challengeId: String) -> String?
    func prune(nowMs: Int64)
}

public final class InMemoryAuthChallengeStore: AuthChallengeStore, @unchecked Sendable {
    public static let defaultMaxPendingSessions = 256
    public static let defaultMaxPerOwner = 4
    public static let defaultTtlMs: Int64 = 15 * 60 * 1000

    private let lock = NSLock()
    private var sessions: [String: PendingSession] = [:]
    private var order: [String] = []
    private let maxEntries: Int
    private let maxPerOwner: Int
    private let ttlMs: Int64

    public init(maxEntries: Int = InMemoryAuthChallengeStore.defaultMaxPendingSessions,
                maxPerOwner: Int = InMemoryAuthChallengeStore.defaultMaxPerOwner,
                ttlMs: Int64 = InMemoryAuthChallengeStore.defaultTtlMs) {
        self.maxEntries = maxEntries
        self.maxPerOwner = maxPerOwner
        self.ttlMs = ttlMs
    }

    public var size: Int {
        lock.lock()
        defer { lock.unlock() }
        return sessions.count
    }

    private func removeLocked(_ id: String) {
        guard sessions.removeValue(forKey: id) != nil else { return }
        if let idx = order.firstIndex(of: id) { order.remove(at: idx) }
    }

    /// 调用方必须已持有锁。
    private func pruneLocked(nowMs: Int64) {
        let cutoff = nowMs - ttlMs
        for id in order.reversed() where (sessions[id]?.createdAt ?? 0) < cutoff {
            removeLocked(id)
        }
        while sessions.count > maxEntries, let oldest = order.first {
            removeLocked(oldest)
        }
    }

    public func prune(nowMs: Int64 = AuthHooks.nowMs()) {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(nowMs: nowMs)
    }

    public func get(_ challengeId: String) -> PendingSession? {
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(nowMs: AuthHooks.nowMs())
        return sessions[challengeId]
    }

    public func set(_ challengeId: String, _ session: PendingSession) {
        lock.lock()
        defer { lock.unlock() }

        pruneLocked(nowMs: AuthHooks.nowMs())
        if sessions[challengeId] == nil {
            if let ownerId = session.ownerId, maxPerOwner > 0 {
                var ownerIds: [String] = []
                for id in order where sessions[id]?.ownerId == ownerId {
                    ownerIds.append(id)
                }
                while ownerIds.count >= maxPerOwner {
                    let evictId = ownerIds.removeFirst()
                    removeLocked(evictId)
                }
            }
            while sessions.count >= maxEntries, let oldest = order.first {
                removeLocked(oldest)
            }
        }
        if sessions[challengeId] == nil { order.append(challengeId) }
        sessions[challengeId] = session
    }

    @discardableResult
    public func delete(_ challengeId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard sessions[challengeId] != nil else { return false }
        removeLocked(challengeId)
        return true
    }

    @discardableResult
    public func deleteByOwner(_ ownerId: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        var removed = 0
        for id in order.reversed() where sessions[id]?.ownerId == ownerId {
            removeLocked(id)
            removed += 1
        }
        return removed
    }

    public func getOwner(_ challengeId: String) -> String? {
        get(challengeId)?.ownerId
    }

    /// 按插入顺序导出全部会话标识（仅供测试与诊断）。
    public func allIds() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return order
    }

    /// 按插入顺序导出全部会话（与 `allIds()` 一一对应，仅供测试与诊断）。
    public func allSessions() -> [PendingSession] {
        lock.lock()
        defer { lock.unlock() }
        return order.compactMap { sessions[$0] }
    }
}

public let defaultAuthChallengeStore = InMemoryAuthChallengeStore()

@discardableResult
public func cancelAuthChallenge(
    _ challengeId: String,
    store: any AuthChallengeStore = defaultAuthChallengeStore
) -> Bool {
    store.delete(challengeId)
}

@discardableResult
public func cancelAuthChallengesForOwner(
    _ ownerId: String,
    store: any AuthChallengeStore = defaultAuthChallengeStore
) -> Int {
    store.deleteByOwner(ownerId)
}

public func getAuthChallengeOwner(
    _ challengeId: String,
    store: any AuthChallengeStore = defaultAuthChallengeStore
) -> String? {
    store.getOwner(challengeId)
}
