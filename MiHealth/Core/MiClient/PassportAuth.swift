import Foundation
import Dispatch

// MARK: - 错误与结果类型

enum MiAuthError: Error, Equatable {
    case expired(String)
    case api(code: Int, message: String)
    case network(String)
    case cancelled
}

extension MiAuthError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .expired(let msg): return msg
        case .api(let code, let message): return "\(message) (code \(code))"
        case .network(let msg): return msg
        case .cancelled: return "Cancelled"
        }
    }
}

enum PasswordLoginOutcome {
    case success(MiCredentials)
    case challenge(PendingLoginChallenge)
}

struct PendingLoginChallenge: Equatable {
    var type: String // "captcha" | "otp"
    var message: String
    var challengeId: String
    var channel: String? // "email" | "phone"
    var availableChannels: [String]?
    var maskedTarget: String?
    var notificationUrl: String?
    var captchaImageBase64: String?
    var otpSendNeedsCaptcha: Bool?
}

/// 内存中的待完成登录会话（对应参考 `challengeStore.ts` 的 `PendingSession`），按 challengeId 索引。
struct PendingAuthSession {
    var jar: SimpleCookieJar
    var email: String
    var passwordHash: String
    var deviceId: String
    var meta: (sign: String, qs: String, callback: String)
    var notificationUrl: String? = nil

    // 以下为 OTP / 挑战流程所需的扩展字段（均有默认值，兼容简报的最小构造）。
    var ownerId: String? = nil
    var userId: String? = nil
    var captchaIck: String? = nil
    var createdAt: Foundation.TimeInterval = Date().timeIntervalSince1970
    // OTP 渠道 flag：4 = phone，8 = email。
    var availableFlags: [Int]? = nil
    var activeFlag: Int? = nil
    var captchaFlag: Int? = nil
    var maskedTarget: String? = nil
    var ticketSent: Bool = false
    var otpSendCount: Int = 0
    var otpCaptchaIck: String? = nil
    // 以下为 OTP 流程（参考 otp.ts）额外需要的字段，均有默认值。
    var finalNotificationUrl: String? = nil
    var identityContext: String? = nil
    var verifyPageUrl: String? = nil
    var sessionWarmed: Bool = false
    var sentFlag: Int? = nil
    var channelTargets: [Int: String] = [:]
}

/// 待完成登录会话存储（内存，TTL 15 分钟、最多 256 条、每 owner 最多 4 条）。
final class AuthChallengeStore {
    private let lock = NSLock()
    private var sessions: [String: PendingAuthSession] = [:]
    private var order: [String] = []
    private let ttlSec: Foundation.TimeInterval
    private let maxEntries: Int
    private let maxPerOwner: Int

    init(ttlSec: Foundation.TimeInterval = 15 * 60, maxEntries: Int = 256, maxPerOwner: Int = 4) {
        self.ttlSec = ttlSec
        self.maxEntries = maxEntries
        self.maxPerOwner = maxPerOwner
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return sessions.count
    }

    func put(_ session: PendingAuthSession, id: String) {
        lock.lock(); defer { lock.unlock() }
        pruneLocked(now: Date().timeIntervalSince1970)
        if sessions[id] == nil {
            if let owner = session.ownerId, maxPerOwner > 0 {
                let owned = order.filter { sessions[$0]?.ownerId == owner }
                var toEvict = owned.count - (maxPerOwner - 1)
                for key in owned where toEvict > 0 {
                    sessions.removeValue(forKey: key)
                    order.removeAll { $0 == key }
                    toEvict -= 1
                }
            }
            while sessions.count >= maxEntries, let oldest = order.first {
                order.removeFirst()
                sessions.removeValue(forKey: oldest)
            }
            order.append(id)
        }
        sessions[id] = session
    }

    func get(_ id: String) -> PendingAuthSession? {
        lock.lock(); defer { lock.unlock() }
        pruneLocked(now: Date().timeIntervalSince1970)
        return sessions[id]
    }

    func remove(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        sessions.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    func prune() {
        lock.lock(); defer { lock.unlock() }
        pruneLocked(now: Date().timeIntervalSince1970)
    }

    /// 返回当前所有会话 ID（按写入顺序）。供 `OtpFlow` 在无密码登录后定位新建会话。
    func allIds() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return order
    }

    /// 按邮箱/手机标识查找最近的、带 `notificationUrl` 的待完成会话（供 `OtpFlow` 按 email 调用）。
    func findLatestChallengeId(forEmail email: String, ownerId: String? = nil) -> String? {
        lock.lock(); defer { lock.unlock() }
        pruneLocked(now: Date().timeIntervalSince1970)
        let target = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for id in order.reversed() {
            guard let session = sessions[id] else { continue }
            guard session.ownerId == ownerId else { continue }
            guard let notif = session.notificationUrl, !notif.isEmpty else { continue }
            if session.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == target {
                return id
            }
        }
        return nil
    }

    /// 是否存在同登录标识、`ownerId !=` 传入值、且带 `notificationUrl` 的待完成 OTP 会话。
    /// 同 owner 或 `notificationUrl` 为空的会话（如 87001 图形验证码 challenge）不算，避免误判 owner 不匹配。
    func hasForeignOtpChallenge(forEmail email: String, ownerId: String?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        pruneLocked(now: Date().timeIntervalSince1970)
        let target = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for session in sessions.values {
            guard session.ownerId != ownerId else { continue }
            guard let notif = session.notificationUrl, !notif.isEmpty else { continue }
            if session.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == target {
                return true
            }
        }
        return false
    }

    private func pruneLocked(now: Foundation.TimeInterval) {
        let cutoff = now - ttlSec
        for (id, session) in Array(sessions) where session.createdAt < cutoff {
            sessions.removeValue(forKey: id)
            order.removeAll { $0 == id }
        }
        while sessions.count > maxEntries, let oldest = order.first {
            order.removeFirst()
            sessions.removeValue(forKey: oldest)
        }
    }
}

// MARK: - STS 结果

struct StsResult: Equatable {
    var serviceToken: String
    var ssecurity: String
    var region: String
    var cUserId: String
    var userId: String
    var passToken: String
    var finalUrl: String
}

// MARK: - 区域探测抽象

/// 健康云最新数据拉取抽象；任务 8 的 `MiDataClient` 可直接遵循此协议替换内部探测实现。
protocol MiLatestFetching {
    func fetchLatest(_ keys: [String], limit: Int) async throws -> [RawFitnessEntry]
}

// MARK: - 区域探测协调器

struct RegionProbeResult {
    var region: String
    var reachable: Bool
    var maxTime: Int
}

/// 并发探测协调器：全部完成或 fresh 命中后宽限到期（或其余探测全部返回）即结算。
final class RegionProbeCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var collected: [RegionProbeResult] = []
    private var settled = false
    private var continuation: CheckedContinuation<[RegionProbeResult], Never>?
    private var graceWorkItem: DispatchWorkItem?
    private let expected: Int

    init(expected: Int) { self.expected = expected }

    func start(_ cont: CheckedContinuation<[RegionProbeResult], Never>) {
        lock.lock()
        continuation = cont
        lock.unlock()
    }

    func record(
        _ result: (region: String, reachable: Bool, maxTime: Int),
        freshCutoff: Int,
        graceSec: Foundation.TimeInterval
    ) {
        lock.lock()
        if settled {
            lock.unlock()
            return
        }
        collected.append(RegionProbeResult(
            region: result.region, reachable: result.reachable, maxTime: result.maxTime
        ))
        if collected.count >= expected {
            finishLocked()
            lock.unlock()
            return
        }
        if result.reachable && result.maxTime >= freshCutoff && graceWorkItem == nil {
            let item = DispatchWorkItem { [weak self] in self?.finishByTimer() }
            graceWorkItem = item
            lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + graceSec, execute: item)
            return
        }
        lock.unlock()
    }

    func finishByTimer() {
        lock.lock()
        finishLocked()
        lock.unlock()
    }

    private func finishLocked() {
        if settled { return }
        settled = true
        graceWorkItem?.cancel()
        graceWorkItem = nil
        let cont = continuation
        continuation = nil
        let snapshot = collected
        cont?.resume(returning: snapshot)
    }
}

// MARK: - PassportAuth

enum PassportAuth {
    /// 健康云数据接口 UA（与参考 `client.ts` 的 `DEFAULT_DATA_UA` 一致）。
    static let dataUserAgent = DEFAULT_PASSPORT_UA
    static let dataAuthKey = "rwelJuWBFJxmbMKD"
    static let regionFreshWindowSec = 7 * 24 * 60 * 60
    static let regionFreshGraceSec: Foundation.TimeInterval = 1.0

    // MARK: 登录

    static func loginWithPassword(
        email: String,
        password: String,
        existingDeviceId: String? = nil,
        captcha: (challengeId: String, code: String)? = nil,
        transport: MiHttpTransport,
        store: AuthChallengeStore,
        ownerId: String? = nil,
        autoSendOtp: Bool = true
    ) async throws -> PasswordLoginOutcome {
        try await performLogin(
            email: email,
            passwordHash: MiCrypto.md5HexUpper(password),
            existingDeviceId: existingDeviceId,
            captcha: captcha,
            transport: transport,
            store: store,
            ownerId: ownerId,
            autoSendOtp: autoSendOtp
        )
    }

    /// 无密码「验证码登录」入口：向 Passport 提交空密码 hash 获取真实的 `notificationUrl`
    /// （由小米服务端下发带 `context` 的 `identity/authStart`），再进入 OTP 发送/校验流程。
    /// 不再本地拼接 `identity/authStart`：缺少服务端 `context` 会被小米以 10012（非法请求）拒绝。
    static func loginWithOtp(
        email: String,
        existingDeviceId: String? = nil,
        captcha: (challengeId: String, code: String)? = nil,
        transport: MiHttpTransport,
        store: AuthChallengeStore,
        ownerId: String? = nil,
        autoSendOtp: Bool = true
    ) async throws -> PasswordLoginOutcome {
        try await performLogin(
            email: email,
            passwordHash: "",
            existingDeviceId: existingDeviceId,
            captcha: captcha,
            transport: transport,
            store: store,
            ownerId: ownerId,
            autoSendOtp: autoSendOtp
        )
    }

    private static func performLogin(
        email: String,
        passwordHash: String,
        existingDeviceId: String?,
        captcha: (challengeId: String, code: String)?,
        transport: MiHttpTransport,
        store: AuthChallengeStore,
        ownerId: String?,
        autoSendOtp: Bool
    ) async throws -> PasswordLoginOutcome {
        store.prune()

        var deviceId: String
        var meta: (sign: String, qs: String, callback: String)
        var effectiveEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        var effectivePasswordHash = passwordHash
        var effectiveOwnerId = ownerId
        let jar: SimpleCookieJar

        if let captcha = captcha {
            guard let prev = store.get(captcha.challengeId),
                  prev.ownerId == ownerId else {
                throw MiAuthError.expired("Captcha session expired. Please try signing in again.")
            }
            let prevJar = prev.jar
            if let ick = prev.captchaIck, !ick.isEmpty {
                prevJar.setOverride(name: "ick", value: ick, domain: ".xiaomi.com")
            }
            jar = prevJar
            deviceId = prev.deviceId
            meta = prev.meta
            effectiveEmail = prev.email
            effectivePasswordHash = prev.passwordHash
            if effectiveOwnerId == nil { effectiveOwnerId = prev.ownerId }
        } else {
            jar = SimpleCookieJar()
            let trimmedId = existingDeviceId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            deviceId = trimmedId.isEmpty ? MiCrypto.generateDeviceId() : trimmedId
            meta = try await fetchMetaLoginData(transport: transport, jar: jar, deviceId: deviceId)
        }

        var fields: [(String, String)] = [
            ("sid", DEFAULT_SID),
            ("hash", effectivePasswordHash),
            ("callback", meta.callback),
            ("qs", meta.qs),
            ("user", effectiveEmail),
            ("_json", "true"),
            ("_locale", "en"),
        ]
        if !meta.sign.isEmpty { fields.append(("_sign", meta.sign)) }
        if let code = captcha?.code {
            let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedCode.isEmpty { fields.append(("captCode", trimmedCode)) }
        }
        let body = formEncode(fields)

        let res = try await fetchWithJar(
            transport: transport, jar: jar,
            url: "\(ACCOUNT_DOMAIN)/pass/serviceLoginAuth2",
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: body
        )
        if let captcha = captcha {
            store.remove(captcha.challengeId)
        }

        let rawAuthText = stripXiaomiJsonPrefix(res.text)
        let obj = try parsePassportJson(res, "serviceLoginAuth2")
        let code = jsonInt(obj, "code") ?? -1

        let location = jsonString(obj, "location")
        let ssecurity = jsonString(obj, "ssecurity")
        if code == 0, !location.isEmpty, !ssecurity.isEmpty {
            let credentials = try await exchangeAuthObject(
                transport: transport, jar: jar, res: res, obj: obj,
                deviceId: deviceId, oldPassToken: "", rawText: rawAuthText, throwAuthExpired: false
            )
            return .success(credentials)
        }

        // 图形验证码（87001）
        let captchaUrlRaw = jsonString(obj, "captchaUrl")
        if !captchaUrlRaw.isEmpty {
            let capUrl = absAccountUrl(captchaUrlRaw)
            guard isAllowedXiaomiHost(capUrl) else {
                throw MiAuthError.network("Blocked unexpected captcha URL host.")
            }
            let imgRes = try await fetchWithJar(
                transport: transport, jar: jar, url: capUrl,
                method: "GET", responseType: .bytes
            )
            let imgBytes = imgRes.bytes ?? Data()
            let captchaIck = getHeader(imgRes, "ick") ?? jar.find("ick")
            let challengeId = MiCrypto.generateDeviceId()
            var session = PendingAuthSession(
                jar: jar, email: effectiveEmail, passwordHash: effectivePasswordHash,
                deviceId: deviceId, meta: meta, notificationUrl: nil
            )
            session.ownerId = effectiveOwnerId
            session.captchaIck = captchaIck
            session.createdAt = Date().timeIntervalSince1970
            store.put(session, id: challengeId)
            let challenge = PendingLoginChallenge(
                type: "captcha",
                message: "Xiaomi requires a captcha verification.",
                challengeId: challengeId,
                channel: nil,
                availableChannels: nil,
                maskedTarget: nil,
                notificationUrl: nil,
                captchaImageBase64: "data:image/jpeg;base64,\(MiCrypto.base64(imgBytes))",
                otpSendNeedsCaptcha: nil
            )
            return .challenge(challenge)
        }

        // 2FA / 邮箱或短信 OTP 验证
        let notifRaw = jsonString(obj, "notificationUrl")
        if !notifRaw.isEmpty {
            let challengeId = MiCrypto.generateDeviceId()
            let notificationUrl = absAccountUrl(notifRaw)
            var session = PendingAuthSession(
                jar: jar, email: effectiveEmail, passwordHash: effectivePasswordHash,
                deviceId: deviceId, meta: meta, notificationUrl: notificationUrl
            )
            session.ownerId = effectiveOwnerId
            session.userId = jsonString(obj, "userId")
            session.createdAt = Date().timeIntervalSince1970
            store.put(session, id: challengeId)

            let flag = extractFlagFromUrl(notificationUrl)
            var channel: String = flag == 4 ? "phone" : "email"
            var availableChannels: [String] = flag == 4 ? ["phone"] : ["email"]
            var maskedTarget = ""
            var captchaImageBase64: String? = nil
            var otpSendNeedsCaptcha: Bool? = nil
            var message = flag == 4
                ? "SMS verification code required. Please request a verification code."
                : "Email verification code required. Please request a verification code."

            if autoSendOtp {
                // 与旧版 / 参考实现一致：密码或验证码登录进入 OTP 挑战后自动发送验证码，
                // 并开启通道回退（短信失败可尝试邮箱，反之亦然）。
                do {
                    let sent = try await OtpFlow.sendEmailOtp(
                        email: effectiveEmail,
                        transport: transport,
                        store: store,
                        options: SendOtpOptions(allowChannelFallback: true),
                        ownerId: effectiveOwnerId
                    )
                    channel = sent.channel.rawValue
                    availableChannels = sent.availableChannels.map(\.rawValue)
                    maskedTarget = sent.maskedTarget
                    captchaImageBase64 = sent.captchaImageBase64
                    otpSendNeedsCaptcha = sent.otpSendNeedsCaptcha
                    message = sent.message ?? (sent.otpSendNeedsCaptcha == true
                        ? OtpFlow.formatOtpCaptchaMessage(channel: sent.channel, maskedTarget: maskedTarget)
                        : OtpFlow.formatOtpSentMessage(channel: sent.channel, maskedTarget: maskedTarget))
                } catch {
                    if let updated = store.get(challengeId) {
                        if let flags = updated.availableFlags, !flags.isEmpty {
                            availableChannels = flags.map { OtpFlow.flagToChannel($0).rawValue }
                            channel = OtpFlow.flagToChannel(updated.activeFlag ?? flags[0]).rawValue
                        }
                    }
                    let reason: String
                    if let authError = error as? MiAuthError {
                        reason = authError.errorDescription ?? "\(authError)"
                    } else {
                        reason = error.localizedDescription
                    }
                    message = "Could not auto-send verification code (\(reason)). Please click Resend or try another verification method."
                }
            }

            let challenge = PendingLoginChallenge(
                type: "otp",
                message: message,
                challengeId: challengeId,
                channel: channel,
                availableChannels: availableChannels,
                maskedTarget: maskedTarget,
                notificationUrl: notificationUrl,
                captchaImageBase64: captchaImageBase64,
                otpSendNeedsCaptcha: otpSendNeedsCaptcha
            )
            return .challenge(challenge)
        }

        if code == 0 {
            // 服务端返回 code 0 但缺少 location/ssecurity：登录流程未完成，
            // 不应把 0 当作服务端错误码展示给用户。
            throw MiAuthError.expired("Xiaomi login did not complete. Please sign in again.")
        }
        let desc = nonEmpty(jsonString(obj, "desc"))
            ?? nonEmpty(jsonString(obj, "description"))
            ?? "Xiaomi login failed (code \(code))"
        throw MiAuthError.api(code: code, message: desc)
    }

    static func fetchMetaLoginData(
        transport: MiHttpTransport, jar: SimpleCookieJar, deviceId: String
    ) async throws -> (sign: String, qs: String, callback: String) {
        jar.set(name: "deviceId", value: deviceId, domain: ".xiaomi.com")
        let url = "\(ACCOUNT_DOMAIN)/pass/serviceLogin?sid=\(percentEncode(DEFAULT_SID))&_json=true"
        let res = try await fetchWithJar(transport: transport, jar: jar, url: url, method: "GET")
        let obj = try parsePassportJson(res, "serviceLogin")
        let sign = jsonString(obj, "_sign")
        let qsRaw = jsonString(obj, "qs")
        let qs = qsRaw.isEmpty ? "?sid=\(DEFAULT_SID)&_json=true" : qsRaw
        let callbackRaw = jsonString(obj, "callback")
        let callback = callbackRaw.isEmpty ? DEFAULT_STS_CALLBACK : callbackRaw
        return (sign: sign, qs: qs, callback: callback)
    }

    // MARK: 凭据交换

    static func exchangeAuthObject(
        transport: MiHttpTransport,
        jar: SimpleCookieJar,
        res: MiHttpResponse,
        obj: [String: Any],
        deviceId: String,
        oldPassToken: String = "",
        rawText: String = "",
        throwAuthExpired: Bool = false
    ) async throws -> MiCredentials {
        let rawObjUserId = jsonString(obj, "userId").trimmingCharacters(in: .whitespacesAndNewlines)
        let cookieUserId = extractHeaderOrCookie(res, jar, "userId").trimmingCharacters(in: .whitespacesAndNewlines)
        let userId = rawObjUserId.isEmpty ? cookieUserId : rawObjUserId
        let ssecurity = jsonString(obj, "ssecurity")
        let rawNonce = extractRawNonce(rawText)
        let nonce = rawNonce.isEmpty ? jsonString(obj, "nonce") : rawNonce
        let location = jsonString(obj, "location")

        let rawHeaderPass = getHeader(res, "passToken")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let headerPass = isValidTokenValue(rawHeaderPass) ? rawHeaderPass : ""
        let rawBodyPass = jsonString(obj, "passToken").trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyPassToken = isValidTokenValue(rawBodyPass) ? rawBodyPass : ""
        let cookiePassToken = jar.find("passToken") ?? ""
        var passToken = !headerPass.isEmpty ? headerPass
            : (!bodyPassToken.isEmpty ? bodyPassToken
                : (!cookiePassToken.isEmpty ? cookiePassToken : oldPassToken))

        if !oldPassToken.isEmpty, !bodyPassToken.isEmpty, bodyPassToken != oldPassToken,
           let rePassTokenHeader = getHeader(res, "re-pass-token") {
            if rePassTokenHeader.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                != MiCrypto.md5HexUpper(oldPassToken) {
                passToken = oldPassToken
            }
        }

        if location.isEmpty || ssecurity.isEmpty {
            let msg = "Xiaomi login did not return STS location/ssecurity."
            throw throwAuthExpired ? MiAuthError.expired(msg) : MiAuthError.api(code: -1, message: msg)
        }

        var stsUrl = absAccountUrl(location)
        if !nonce.isEmpty, !stsUrl.contains("clientSign=") {
            let sign = percentEncode(MiCrypto.computeClientSign(nonce: nonce, ssecurity: ssecurity))
            let sep = stsUrl.contains("?") ? "&" : "?"
            stsUrl = "\(stsUrl)\(sep)clientSign=\(sign)&_userIdNeedEncrypt=true"
        }

        // 独立新建 STS cookie jar，避免 account.xiaomi.com 的 Cookie 冒充 miothealth serviceToken。
        let stsJar = SimpleCookieJar()
        stsJar.set(name: "deviceId", value: deviceId, domain: ".xiaomi.com")
        let sts = try await followStsRedirects(transport: transport, jar: stsJar, startUrl: stsUrl)
        if sts.serviceToken.isEmpty {
            let msg = "Failed to obtain serviceToken from Xiaomi STS redirect."
            throw throwAuthExpired ? MiAuthError.expired(msg) : MiAuthError.api(code: -1, message: msg)
        }

        let cUserIdRaw = nonEmpty(jsonString(obj, "cUserId"))
            ?? nonEmpty(jsonString(obj, "encryptedUserId"))
            ?? nonEmpty(sts.cUserId)
            ?? ""

        let resolvedUserId = userId.isEmpty ? sts.userId.trimmingCharacters(in: .whitespacesAndNewlines) : userId
        if resolvedUserId.isEmpty {
            let msg = "Xiaomi login did not return a valid userId."
            throw throwAuthExpired ? MiAuthError.expired(msg) : MiAuthError.api(code: -1, message: msg)
        }

        let finalPassToken = passToken.isEmpty ? sts.passToken : passToken
        return MiCredentials(
            userId: resolvedUserId,
            ssecurity: ssecurity,
            serviceToken: sts.serviceToken,
            passToken: finalPassToken,
            deviceId: deviceId,
            region: normalizeMiRegion(sts.region),
            cUserId: cUserIdRaw.isEmpty ? nil : cUserIdRaw
        )
    }

    static func followStsRedirects(
        transport: MiHttpTransport, jar: SimpleCookieJar, startUrl: String, maxHops: Int = 12
    ) async throws -> StsResult {
        try await followStsRedirectsInternal(
            transport: transport, jar: jar, startUrl: startUrl, maxHops: maxHops, stopOnServiceToken: true
        )
    }

    /// 完整版 STS 跟随（供 OTP 流程使用 `stopOnServiceToken: false` 时处理 Auth2/end 首跳 Tips 页面）。
    static func followStsRedirectsInternal(
        transport: MiHttpTransport,
        jar: SimpleCookieJar,
        startUrl: String,
        maxHops: Int,
        stopOnServiceToken: Bool
    ) async throws -> StsResult {
        guard isAllowedXiaomiHost(startUrl) else {
            throw MiAuthError.network("Blocked unexpected STS URL host.")
        }
        var currentUrl = startUrl
        var region = extractRegionFromUrl(startUrl) ?? ""
        var serviceToken = ""
        var ssecurity = ""
        var cUserId = ""
        var userId = ""
        var passToken = ""
        var tipsRetried = false

        for _ in 0..<maxHops {
            let res = try await fetchWithJar(transport: transport, jar: jar, url: currentUrl, method: "GET")
            if let detected = extractRegionFromUrl(currentUrl), !detected.isEmpty, region.isEmpty {
                region = detected
            }

            if let pragmaSsec = parseExtensionPragmaSsecurity(res), !pragmaSsec.isEmpty {
                ssecurity = pragmaSsec
            }

            let headerToken = nonEmpty(getHeader(res, "\(DEFAULT_SID)_serviceToken"))
                ?? nonEmpty(getHeader(res, "serviceToken"))
            if let headerToken = headerToken, isValidTokenValue(headerToken) {
                serviceToken = headerToken.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let jarToken = jar.findServiceToken(DEFAULT_SID) {
                serviceToken = jarToken
            }

            let hcUserId = extractHeaderOrCookie(res, jar, "cUserId")
            if !hcUserId.isEmpty { cUserId = hcUserId }
            let hUserId = extractHeaderOrCookie(res, jar, "userId")
            if !hUserId.isEmpty { userId = hUserId }
            let hPassToken = extractHeaderOrCookie(res, jar, "passToken")
            if !hPassToken.isEmpty { passToken = hPassToken }

            let location = getHeader(res, "location")
            if (300..<400).contains(res.status), let location = location, !location.isEmpty {
                guard let nextUrl = resolveUrl(location, relativeTo: currentUrl) else {
                    throw MiAuthError.network("Blocked unexpected STS redirect host: invalid location")
                }
                guard isAllowedXiaomiHost(nextUrl) else {
                    let host = URL(string: nextUrl)?.host ?? nextUrl
                    throw MiAuthError.network("Blocked unexpected STS redirect host: \(host)")
                }
                if let locRegion = extractRegionFromUrl(nextUrl), !locRegion.isEmpty {
                    region = locRegion
                }
                if stopOnServiceToken && !serviceToken.isEmpty { break }
                currentUrl = nextUrl
                continue
            }

            // Xiaomi Auth2/end 首次 GET 可能返回 HTTP 200 HTML "Xiaomi Account - Tips"，
            // 立即重试第二次 GET 即可得到 302 + extension-pragma。
            if !stopOnServiceToken && !tipsRetried && res.status == 200
                && res.text.contains("Xiaomi Account - Tips") {
                tipsRetried = true
                continue
            }

            // Auth2/end 以 extension-pragma 返回 ssecurity 且正文内联 STS URL 时继续跟随。
            if !stopOnServiceToken && !ssecurity.isEmpty && serviceToken.isEmpty && !res.text.isEmpty,
               let stsMatch = firstMatch(
                in: res.text,
                pattern: "https://[a-z0-9.-]*(?:hlth\\.io\\.mi\\.com|sts[^\\s\"'<>]*)[^\\s\"'<>]*",
                options: [.caseInsensitive]
               ),
               isAllowedXiaomiHost(stsMatch), stsMatch != currentUrl {
                currentUrl = stsMatch
                continue
            }

            break
        }

        return StsResult(
            serviceToken: serviceToken,
            ssecurity: ssecurity,
            region: region,
            cUserId: cUserId,
            userId: userId,
            passToken: passToken,
            finalUrl: currentUrl
        )
    }

    // MARK: 刷新会话

    static func refreshSession(_ current: MiCredentials, transport: MiHttpTransport) async throws -> MiCredentials {
        if current.passToken.isEmpty || current.userId.isEmpty {
            throw MiAuthError.expired("Cannot refresh Mi session without passToken and userId.")
        }

        let trimmedDeviceId = current.deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let deviceId = trimmedDeviceId.isEmpty ? MiCrypto.generateDeviceId() : trimmedDeviceId
        let jar = SimpleCookieJar()
        jar.set(name: "deviceId", value: deviceId, domain: ".xiaomi.com")
        jar.set(name: "userId", value: current.userId, domain: ".xiaomi.com")
        jar.set(name: "passToken", value: current.passToken, domain: ".xiaomi.com")

        let query = formEncode([
            ("sid", DEFAULT_SID),
            ("_json", "true"),
            ("callback", DEFAULT_STS_CALLBACK),
            ("d", deviceId),
        ])
        let res = try await fetchWithJar(
            transport: transport, jar: jar,
            url: "\(ACCOUNT_DOMAIN)/pass/serviceLogin?\(query)", method: "GET"
        )
        let rawText = stripXiaomiJsonPrefix(res.text)
        let obj = try parsePassportJson(res, "refreshSession serviceLogin")
        let code = jsonInt(obj, "code") ?? -1
        let location = jsonString(obj, "location")
        let ssecurity = jsonString(obj, "ssecurity")
        if code != 0 || location.isEmpty || ssecurity.isEmpty {
            throw MiAuthError.expired("Mi session refresh rejected (code \(code)). Please sign in again.")
        }

        let refreshed = try await exchangeAuthObject(
            transport: transport, jar: jar, res: res, obj: obj,
            deviceId: deviceId, oldPassToken: current.passToken,
            rawText: rawText, throwAuthExpired: true
        )
        let region = nonEmpty(current.region) ?? refreshed.region
        let cUserId = nonEmpty(refreshed.cUserId ?? "") ?? current.cUserId
        return MiCredentials(
            userId: refreshed.userId,
            ssecurity: refreshed.ssecurity,
            serviceToken: refreshed.serviceToken,
            passToken: refreshed.passToken,
            deviceId: refreshed.deviceId,
            region: region,
            cUserId: cUserId
        )
    }

    // MARK: 区域发现

    static func discoverRegion(
        _ credentials: MiCredentials,
        transport: MiHttpTransport,
        nowSec: Int? = nil,
        timeoutMs: Int = 5_000
    ) async throws -> String {
        try await discoverRegionWithFetcher(
            credentials, transport: transport, nowSec: nowSec, timeoutMs: timeoutMs,
            graceSec: PassportAuth.regionFreshGraceSec
        ) { creds, region in
            let client = RegionProbeClient(credentials: creds, region: region, transport: transport, timeoutMs: timeoutMs)
            return MiAnyLatestFetcher(client)
        }
    }

    /// 可注入 fetcher 的通用区域发现实现；任务 8 的 `MiDataClient` 可复用。
    static func discoverRegionWithFetcher(
        _ credentials: MiCredentials,
        transport: MiHttpTransport,
        nowSec: Int? = nil,
        timeoutMs: Int = 5_000,
        graceSec: Foundation.TimeInterval = PassportAuth.regionFreshGraceSec,
        fetcher: (MiCredentials, String) -> MiLatestFetching
    ) async throws -> String {
        let loginRegion = normalizeMiRegion(credentials.region)
        let now = nowSec ?? Int(Date().timeIntervalSince1970)
        let freshCutoff = now - PassportAuth.regionFreshWindowSec
        let regions = ALL_MI_REGIONS
        let coordinator = RegionProbeCoordinator(expected: regions.count)
        let results: [RegionProbeResult] = await withCheckedContinuation {
            (cont: CheckedContinuation<[RegionProbeResult], Never>) in
            coordinator.start(cont)
            for region in regions {
                let fetcherForRegion = fetcher(credentials, region)
                let cutoff = freshCutoff
                let grace = graceSec
                Task {
                    let res = await PassportAuth.probeRegionShard(fetcher: fetcherForRegion, region: region)
                    coordinator.record(res, freshCutoff: cutoff, graceSec: grace)
                }
            }
        }
        let withData = results.filter { $0.reachable && $0.maxTime > 0 }
        if let best = withData.max(by: { $0.maxTime < $1.maxTime }) {
            return best.region
        }
        // 活跃 shard 瞬时超时且其它 shard 均为空时，不迁移到任意空 shard。
        return loginRegion
    }

    private static func probeRegionShard(
        fetcher: MiLatestFetching, region: String
    ) async -> (region: String, reachable: Bool, maxTime: Int) {
        do {
            let rows = try await fetcher.fetchLatest(["sleep", "heart_rate", "steps"], limit: 3)
            let maxTime = rows.reduce(0) { max($0, $1.time) }
            return (region: region, reachable: true, maxTime: maxTime)
        } catch {
            return (region: region, reachable: false, maxTime: 0)
        }
    }

    // MARK: - 内部工具

    private static func parseExtensionPragmaSsecurity(_ res: MiHttpResponse) -> String? {
        guard let raw = getHeader(res, "extension-pragma"), !raw.isEmpty else { return nil }
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data),
              let parsed = json as? [String: Any] else {
            return nil
        }
        let ssec = (parsed["ssecurity"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ssec.isEmpty ? nil : ssec
    }

    private static func extractFlagFromUrl(_ url: String) -> Int? {
        guard let comps = URLComponents(string: url) else { return nil }
        if let flag = comps.queryItems?.first(where: { $0.name == "flag" })?.value {
            return Int(flag)
        }
        return nil
    }

    fileprivate static func jsonString(_ obj: [String: Any], _ key: String) -> String {
        guard let value = obj[key] else { return "" }
        if value is NSNull { return "" }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return "\(value)"
    }

    fileprivate static func jsonInt(_ obj: [String: Any], _ key: String) -> Int? {
        guard let value = obj[key], !(value is NSNull) else { return nil }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    fileprivate static func nonEmpty(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}

// MARK: - 表单/URL 编码

func formEncode(_ pairs: [(String, String)]) -> String {
    pairs.map { "\(percentEncode($0.0))=\(percentEncode($0.1))" }.joined(separator: "&")
}

/// 仅保留 ASCII 字母数字的编码集合（避免非 ASCII 字母被原样保留导致表单主体非法）。
private let asciiAlphanumerics: CharacterSet = {
    var cs = CharacterSet()
    cs.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
    return cs
}()

/// `application/x-www-form-urlencoded` 分量编码（空格 → `+`）。
func percentEncode(_ s: String) -> String {
    var allowed = asciiAlphanumerics
    allowed.insert(charactersIn: "-._*")
    let encoded = s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    return encoded.replacingOccurrences(of: " ", with: "+")
}

/// JS `encodeURIComponent` 等价（保留 `-_.!~*'()`）。
func encodeURIComponent(_ s: String) -> String {
    var allowed = asciiAlphanumerics
    allowed.insert(charactersIn: "-_.!~*'()")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}

/// 以 base URL 解析相对跳转地址。
func resolveUrl(_ location: String, relativeTo base: String) -> String? {
    guard let baseURL = URL(string: base) else { return nil }
    return URL(string: location, relativeTo: baseURL)?.absoluteURL.absoluteString
}

func firstMatch(in text: String, pattern: String, options: NSRegularExpression.Options = []) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
    let ns = text as NSString
    guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return ns.substring(with: m.range)
}

// MARK: - 区域探测默认实现（加密 POST get_latest_fitness_data）

/// 轻量健康云探测客户端。任务 8 的 `MiDataClient` 成熟后可替换此实现（遵循 `MiLatestFetching`）。
struct RegionProbeClient: MiLatestFetching {
    let credentials: MiCredentials
    let region: String
    let transport: MiHttpTransport
    let timeoutMs: Int

    func fetchLatest(_ keys: [String], limit: Int) async throws -> [RawFitnessEntry] {
        let host = miHealthHost(region)
        let path = "/app/v1/data/get_latest_fitness_data"
        let params: [[String: Any]] = keys.map { ["key": $0, "limit": limit] }
        let payload: [String: Any] = ["params": params]
        let plaintext = Self.serializeJSON(payload)
        let encrypted = MiCrypto.buildEncryptedRequest(
            path: path, ssecurity: credentials.ssecurity, plaintext: plaintext
        )
        let form = formEncode([
            ("_nonce", encrypted.nonce),
            ("data", encrypted.data),
            ("rc4_hash__", encrypted.rc4Hash),
            ("signature", encrypted.signature),
        ])
        let identity = (credentials.cUserId.map { !$0.isEmpty } ?? false)
            ? "cUserId=\(credentials.cUserId ?? "")"
            : "userId=\(credentials.userId)"
        let cookie = [
            "serviceToken=\(credentials.serviceToken)",
            identity,
            "PassportDeviceId=\(credentials.deviceId)",
            "locale=en",
            "auth_key=\(PassportAuth.dataAuthKey)",
        ].joined(separator: "; ")
        let res = try await transport.request(MiHttpRequest(
            url: "https://\(host)\(path)",
            method: "POST",
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "User-Agent": PassportAuth.dataUserAgent,
                "Cookie": cookie,
            ],
            body: form,
            redirect: .follow,
            responseType: .text,
            timeoutMs: timeoutMs
        ))
        if res.status == 401 || res.status == 403 {
            throw MiAuthError.expired("Mi cloud rejected session (HTTP \(res.status))")
        }
        if !res.ok {
            throw MiAuthError.network("Mi cloud HTTP \(res.status): \(res.text.prefix(160))")
        }
        let bodyText = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if bodyText.isEmpty {
            throw MiAuthError.network("Mi cloud empty response (HTTP \(res.status))")
        }
        var decrypted = bodyText
        if !bodyText.hasPrefix("{") {
            decrypted = MiCrypto.decryptMiResponseText(signedNonce: encrypted.signedNonce, responseBase64: bodyText)
        }
        guard let data = decrypted.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data),
              let root = json as? [String: Any] else {
            throw MiAuthError.expired("Mi cloud response is not valid JSON; session expired.")
        }
        let code = PassportAuth.jsonInt(root, "code") ?? 0
        if code != 0 {
            let msg = PassportAuth.jsonString(root, "message").isEmpty ? "Mi error \(code)" : PassportAuth.jsonString(root, "message")
            throw MiAuthError.api(code: code, message: msg)
        }
        return Self.parseLatestEntries(root)
    }

    static func parseLatestEntries(_ root: [String: Any]) -> [RawFitnessEntry] {
        var items: [[String: Any]] = []
        if let result = root["result"] as? [String: Any] {
            if let list = result["data_list"] as? [[String: Any]] {
                items = list
            }
        } else if let list = root["result"] as? [[String: Any]] {
            items = list
        }
        var out: [RawFitnessEntry] = []
        for item in items {
            if let subs = item["data_list"] as? [[String: Any]] {
                for sub in subs where sub["value"] != nil {
                    out.append(makeEntry(sub, fallback: item))
                }
            } else if item["value"] != nil {
                out.append(makeEntry(item, fallback: nil))
            }
        }
        return out
    }

    private static func makeEntry(_ item: [String: Any], fallback: [String: Any]?) -> RawFitnessEntry {
        let key = (item["key"] as? String) ?? (fallback?["key"] as? String)
        let time = intValue(item["time"]) ?? 0
        var valueStr = ""
        if let s = item["value"] as? String {
            valueStr = s
        } else if let v = item["value"] {
            valueStr = "\(v)"
        }
        let sid = (item["sid"] as? String) ?? (fallback?["sid"] as? String)
        var zoneOffset: Int?
        if let z = intValue(item["zone_offset"]) {
            zoneOffset = z
        } else if let z = intValue(fallback?["zone_offset"]) {
            zoneOffset = z
        }
        return RawFitnessEntry(key: key, time: time, value: valueStr, sid: sid, zoneOffset: zoneOffset)
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        if let i = raw as? Int { return i }
        return nil
    }

    /// 简单 JSON 序列化（保持键序：params → 每项 key、limit）。
    static func serializeJSON(_ payload: [String: Any]) -> String {
        guard let params = payload["params"] as? [[String: Any]] else { return "{}" }
        let parts = params.map { p -> String in
            let key = (p["key"] as? String) ?? ""
            let limit = intValue(p["limit"]) ?? 0
            return "{\"key\":\"\(escapeJSON(key))\",\"limit\":\(limit)}"
        }
        return "{\"params\":[\(parts.joined(separator: ","))]}"
    }

    private static func escapeJSON(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}

/// 类型擦除包装，便于 `discoverRegionWithFetcher` 的闭包返回。
struct MiAnyLatestFetcher: MiLatestFetching {
    private let fetch: ([String], Int) async throws -> [RawFitnessEntry]
    init<F: MiLatestFetching>(_ base: F) {
        self.fetch = { keys, limit in try await base.fetchLatest(keys, limit: limit) }
    }
    func fetchLatest(_ keys: [String], limit: Int) async throws -> [RawFitnessEntry] {
        try await fetch(keys, limit)
    }
}
