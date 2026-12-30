import Foundation

// MARK: - OTP 类型

enum OtpChannel: String, Equatable {
    case email
    case phone
}

struct SendOtpOptions: Equatable {
    var channel: OtpChannel? = nil
    var captchaCode: String? = nil
    var allowChannelFallback: Bool = false
    /// 仅无密码「验证码登录」路径可设为 true：会话缺失时通过 Passport 无密码登录
    /// （`PassportAuth.loginWithOtp`）获取服务端下发的真实 `notificationUrl` 并新建会话。
    /// 默认 false，与参考一致：会话缺失/过期直接抛 `MiAuthError.expired`。
    var createIfMissing: Bool = false
    /// 新建会话时沿用的稳定设备指纹（可选）。
    var existingDeviceId: String? = nil
    /// 无密码登录本身被小米要求图形验证码（87001）时的挑战 ID 与用户填写的验证码。
    var loginCaptchaChallengeId: String? = nil
    var loginCaptchaCode: String? = nil
}

struct SendOtpResult: Equatable {
    var channel: OtpChannel
    var availableChannels: [OtpChannel]
    var maskedTarget: String
    var sent: Bool
    var captchaImageBase64: String? = nil
    var otpSendNeedsCaptcha: Bool? = nil
    var message: String? = nil
    /// 无密码登录被要求图形验证码时返回的挑战（图片 + challengeId）。
    var loginCaptcha: PendingLoginChallenge? = nil
}

/// 小米 Passport 邮箱/手机短信 OTP 登录流程（移植自参考 `auth/otp.ts`）。
///
/// 渠道 flag：4 = phone（短信），8 = email。
/// 参考实现以 `challengeId` 索引内存会话；Swift 版本按简报接口以 `email`（登录标识）查找
/// `AuthChallengeStore` 中 `PassportAuth.loginWithPassword` 保存的待完成会话，并原地回写更新。
enum OtpFlow {

    // MARK: - 渠道映射

    static func flagToChannel(_ flag: Int) -> OtpChannel {
        flag == 4 ? .phone : .email
    }

    static func channelToFlag(_ channel: OtpChannel) -> Int {
        channel == .phone ? 4 : 8
    }

    static func flagApiSuffix(_ flag: Int) -> String {
        flag == 4 ? "Phone" : "Email"
    }

    static func looksLikePhoneIdentifier(_ identifier: String) -> Bool {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("@") { return false }
        return trimmed.range(of: "^\\+?[0-9][0-9\\s-]{6,18}$", options: .regularExpression) != nil
    }

    // MARK: - 文案

    static func formatOtpSentMessage(channel: OtpChannel, maskedTarget: String) -> String {
        if channel == .phone {
            return maskedTarget.isEmpty
                ? "SMS verification code sent to your Mi account phone. Enter the 6-digit code below."
                : "SMS verification code sent to \(maskedTarget). Enter the 6-digit code below."
        }
        return maskedTarget.isEmpty
            ? "Verification code sent to your Mi account email. Enter the 6-digit code below."
            : "Verification code sent to \(maskedTarget). Enter the 6-digit code below."
    }

    static func formatOtpCaptchaMessage(channel: OtpChannel, maskedTarget: String) -> String {
        let channelName = channel == .phone ? "SMS" : "email"
        return maskedTarget.isEmpty
            ? "Enter the captcha below to send the \(channelName) verification code."
            : "Enter the captcha below to send the \(channelName) code to \(maskedTarget)."
    }

    // MARK: - 对外接口

    /// 发送（或重发）验证码。按 `email` 查找待完成会话；会话缺失/属于其他 owner 时默认抛
    /// `MiAuthError.expired`（与参考一致）。仅当 `options.createIfMissing == true`（任务 17
    /// 「验证码登录」路径）才新建无密码 OTP 会话。
    static func sendEmailOtp(
        email: String,
        transport: MiHttpTransport,
        store: AuthChallengeStore,
        options: SendOtpOptions = SendOtpOptions(),
        ownerId: String? = nil
    ) async throws -> SendOtpResult {
        store.prune()
        let identifier = email.trimmingCharacters(in: .whitespacesAndNewlines)

        let sessionId: String
        var session: PendingAuthSession
        switch resolveSession(identifier: identifier, ownerId: ownerId, store: store) {
        case .found(let foundId):
            guard let existing = store.get(foundId) else {
                throw MiAuthError.expired("Verification session expired. Please sign in again.")
            }
            sessionId = foundId
            session = existing
        case .ownerMismatch:
            // 存在同标识但 owner 不同的会话：拒绝访问，绝不静默分叉新会话。
            throw MiAuthError.expired("Verification session expired. Please sign in again.")
        case .missing:
            guard options.createIfMissing, !identifier.isEmpty else {
                throw MiAuthError.expired("Verification session expired. Please sign in again.")
            }
            // 无密码验证码登录：走 Passport 无密码登录获取服务端真实的 notificationUrl
            // （带 context 的 identity/authStart）。不可本地拼接：缺少 context 会被小米
            // 以 10012（非法请求）拒绝。
            var loginCaptcha: (challengeId: String, code: String)? = nil
            if let cid = options.loginCaptchaChallengeId,
               let ccode = options.loginCaptchaCode,
               !ccode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                loginCaptcha = (challengeId: cid, code: ccode)
            }
            let knownIds = Set(store.allIds())
            let outcome = try await PassportAuth.loginWithOtp(
                email: identifier,
                existingDeviceId: options.existingDeviceId,
                captcha: loginCaptcha,
                transport: transport,
                store: store,
                ownerId: ownerId,
                autoSendOtp: false
            )
            guard case .challenge(let challenge) = outcome else {
                throw MiAuthError.api(code: -1, message: "Unexpected login outcome for verification code login.")
            }
            if challenge.type == "captcha" {
                // 无密码登录被要求图形验证码：把图片挑战交回界面；用户提交后带
                // loginCaptchaChallengeId/loginCaptchaCode 重试。
                let fallbackChannel = looksLikePhoneIdentifier(identifier) ? OtpChannel.phone : .email
                return SendOtpResult(
                    channel: fallbackChannel,
                    availableChannels: [fallbackChannel],
                    maskedTarget: "",
                    sent: false,
                    captchaImageBase64: challenge.captchaImageBase64,
                    otpSendNeedsCaptcha: true,
                    message: "Xiaomi requires a captcha verification.",
                    loginCaptcha: challenge
                )
            }
            guard let created = store.allIds().first(where: { !knownIds.contains($0) }),
                  let createdSession = store.get(created),
                  let notif = createdSession.notificationUrl, !notif.isEmpty else {
                throw MiAuthError.api(code: -1, message: challenge.message)
            }
            sessionId = created
            session = createdSession
        }

        let result: SendOtpResult
        do {
            result = try await performSendOtp(session: &session, transport: transport, options: options)
        } catch {
            // 失败时保存已更新的会话状态（例如已获取的 captcha ick 或可用渠道），以便重试。
            store.put(session, id: sessionId)
            throw error
        }
        store.put(session, id: sessionId)
        return result
    }

    /// 校验验证码并换取凭据。验证码错误保留会话以便重试（与参考一致）。
    static func verifyEmailOtp(
        email: String,
        code: String,
        transport: MiHttpTransport,
        store: AuthChallengeStore,
        ownerId: String? = nil
    ) async throws -> MiCredentials {
        store.prune()
        let identifier = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionId: String
        switch resolveSession(identifier: identifier, ownerId: ownerId, store: store) {
        case .found(let foundId):
            sessionId = foundId
        case .ownerMismatch, .missing:
            throw MiAuthError.expired("Verification session expired. Please sign in again.")
        }
        guard var session = store.get(sessionId),
              let notif = session.notificationUrl, !notif.isEmpty else {
            throw MiAuthError.expired("Verification session expired. Please sign in again.")
        }

        let creds: MiCredentials
        do {
            creds = try await performVerifyOtp(
                session: &session, sessionId: sessionId, code: code,
                transport: transport, store: store
            )
        } catch {
            // 验证码错误等可恢复失败保留会话状态（成功路径会移除会话，此时不再回写）。
            if store.get(sessionId) != nil {
                store.put(session, id: sessionId)
            }
            throw error
        }
        return creds
    }

    // MARK: - 会话查找

    private enum SessionLookup {
        case found(String)
        case ownerMismatch
        case missing
    }

    private static func resolveSession(
        identifier: String, ownerId: String?, store: AuthChallengeStore
    ) -> SessionLookup {
        if let id = store.findLatestChallengeId(forEmail: identifier, ownerId: ownerId) {
            return .found(id)
        }
        // 兼容调用方直接传入 challengeId 的情况。
        if let direct = store.get(identifier), let notif = direct.notificationUrl, !notif.isEmpty {
            if direct.ownerId == ownerId {
                return .found(identifier)
            }
            return .ownerMismatch
        }
        // 同标识存在其他 owner 的 OTP 会话 → 拒绝（不得新建 owner=nil 的会话绕过隔离）。
        // 同 owner（或无 notificationUrl 的 captcha 会话）不算，交由调用方按 missing 处理。
        if !identifier.isEmpty,
           store.hasForeignOtpChallenge(forEmail: identifier, ownerId: ownerId) {
            return .ownerMismatch
        }
        return .missing
    }

    // MARK: - 发送核心

    private struct CaptchaFallback {
        var flag: Int
        var maskedTarget: String
        var captchaUrl: String?
        var referer: String
        var verifyPageUrl: String?
        var captchaImageBase64: String?
        var captchaIck: String?
    }

    private enum TicketAttempt {
        case ok(flag: Int, maskedTarget: String)
        case needsCaptcha(
            flag: Int, maskedTarget: String, captchaUrl: String?, referer: String,
            verifyPageUrl: String?, captchaImageBase64: String?, captchaIck: String?
        )
        case failed(flag: Int, code: Int, desc: String, unavailable: Bool)
    }

    private static func performSendOtp(
        session: inout PendingAuthSession,
        transport: MiHttpTransport,
        options: SendOtpOptions
    ) async throws -> SendOtpResult {
        await warmOtpSession(&session, transport: transport)
        let availableFlags: [Int] =
            (session.availableFlags?.isEmpty == false) ? (session.availableFlags ?? []) : [8, 4]

        let candidates: [Int]
        if let channel = options.channel {
            candidates = [channelToFlag(channel)]
        } else if options.allowChannelFallback {
            candidates = availableFlags
        } else {
            let hasCaptchaCode = !(options.captchaCode ?? "").isEmpty
            let targetFlag: Int
            if hasCaptchaCode, let captchaFlag = session.captchaFlag {
                targetFlag = captchaFlag
            } else {
                targetFlag = session.activeFlag ?? availableFlags[0]
            }
            candidates = [targetFlag]
        }

        var captchaFallback: CaptchaFallback? = nil
        var lastError = "Failed to send verification code."
        var lastErrorCode = -1
        var didBreak = false

        for (index, flag) in candidates.enumerated() {
            let deferCaptchaFetch = options.allowChannelFallback
                && (index < candidates.count - 1 || captchaFallback != nil)
            let attempt = try await sendOtpTicketForFlag(
                session: &session, transport: transport, flag: flag,
                captchaCode: options.captchaCode, deferCaptchaFetch: deferCaptchaFetch
            )
            switch attempt {
            case .ok(let flag, let maskedTarget):
                let remainingFlags = session.availableFlags ?? availableFlags
                let availableChannels = remainingFlags.map { flagToChannel($0) }
                let channel = flagToChannel(flag)
                return SendOtpResult(
                    channel: channel,
                    availableChannels: availableChannels,
                    maskedTarget: maskedTarget,
                    sent: true,
                    captchaImageBase64: nil,
                    otpSendNeedsCaptcha: nil,
                    message: formatOtpSentMessage(channel: channel, maskedTarget: maskedTarget)
                )

            case .needsCaptcha(let flag, let maskedTarget, let captchaUrl, let referer,
                               let verifyPageUrl, let captchaImageBase64, let captchaIck):
                if captchaFallback == nil {
                    captchaFallback = CaptchaFallback(
                        flag: flag, maskedTarget: maskedTarget, captchaUrl: captchaUrl,
                        referer: referer, verifyPageUrl: verifyPageUrl,
                        captchaImageBase64: captchaImageBase64, captchaIck: captchaIck
                    )
                }
                if !options.allowChannelFallback {
                    didBreak = true
                }

            case .failed(let failedFlag, let code, let desc, let unavailable):
                lastError = desc
                lastErrorCode = code
                let channelUnusable = unavailable || code == 66108
                if channelUnusable, let flags = session.availableFlags, flags.count > 1 {
                    session.availableFlags = flags.filter { $0 != failedFlag }
                }
            }
            if didBreak { break }
        }

        if let cf = captchaFallback {
            var captchaImageBase64 = cf.captchaImageBase64
            var captchaIck = cf.captchaIck
            if let vp = cf.verifyPageUrl, !vp.isEmpty {
                session.verifyPageUrl = vp
            }
            if (captchaImageBase64 ?? "").isEmpty, let capUrl = cf.captchaUrl, !capUrl.isEmpty {
                let imgRes = try await fetchWithJar(
                    transport: transport, jar: session.jar, url: capUrl, method: "GET",
                    headers: ["Referer": cf.referer], responseType: .bytes
                )
                let imgBytes = imgRes.bytes ?? Data()
                captchaIck = getHeader(imgRes, "ick") ?? session.jar.find("ick")
                captchaImageBase64 = "data:image/jpeg;base64,\(MiCrypto.base64(imgBytes))"
            }
            session.captchaFlag = cf.flag
            if !session.ticketSent {
                session.activeFlag = cf.flag
                session.maskedTarget = cf.maskedTarget
            }
            session.otpCaptchaIck = captchaIck
            let remainingFlags = session.availableFlags ?? availableFlags
            let availableChannels = remainingFlags.map { flagToChannel($0) }
            let channel = flagToChannel(cf.flag)
            return SendOtpResult(
                channel: channel,
                availableChannels: availableChannels,
                maskedTarget: cf.maskedTarget,
                sent: false,
                captchaImageBase64: captchaImageBase64,
                otpSendNeedsCaptcha: true,
                message: formatOtpCaptchaMessage(channel: channel, maskedTarget: cf.maskedTarget)
            )
        }

        let reportedCode = lastErrorCode == 0 ? -1 : lastErrorCode
        throw MiAuthError.api(code: reportedCode, message: lastError)
    }

    // MARK: - 会话预热

    /// 跟随 `notificationUrl` 重定向并请求 `/identity/list`，记录最终 URL 与 `context`。
    static func warmOtpSession(_ session: inout PendingAuthSession, transport: MiHttpTransport) async {
        guard let notificationUrl = session.notificationUrl, !notificationUrl.isEmpty else { return }
        // 建立 identity_session Cookie 后不得重跑 /identity/list，否则会话轮换会让已发送的验证码失效。
        if session.sessionWarmed { return }

        var finalNotificationUrl = notificationUrl
        do {
            let started = try await fetchFollowingRedirects(
                transport: transport, jar: session.jar,
                startUrl: notificationUrl, maxHops: 6
            )
            if !started.finalUrl.isEmpty { finalNotificationUrl = started.finalUrl }
        } catch {
            // 继续使用原始 notificationUrl
        }
        session.finalNotificationUrl = finalNotificationUrl

        var listObj: [String: Any]? = nil
        do {
            guard var comps = URLComponents(string: finalNotificationUrl) else {
                throw MiAuthError.network("Invalid notification URL.")
            }
            comps.path = "/identity/list"
            var items = comps.queryItems ?? []
            if !items.contains(where: { $0.name == "sid" }) {
                items.append(URLQueryItem(name: "sid", value: DEFAULT_SID))
            }
            if !items.contains(where: { $0.name == "_locale" }) {
                items.append(URLQueryItem(name: "_locale", value: "en_US"))
            }
            comps.queryItems = items
            session.identityContext = items.first(where: { $0.name == "context" })?.value ?? ""

            guard let listUrl = comps.url?.absoluteString else {
                throw MiAuthError.network("Invalid identity/list URL.")
            }
            guard isAllowedXiaomiHost(listUrl) else {
                throw MiAuthError.network("Blocked unexpected identity/list host.")
            }
            let listRes = try await fetchWithJar(
                transport: transport, jar: session.jar, url: listUrl, method: "GET",
                headers: ["Referer": finalNotificationUrl]
            )
            if let parsed = try? parsePassportJson(listRes, "identity/list") {
                listObj = parsed
            }
        } catch {
            session.identityContext = queryItem(finalNotificationUrl, "context") ?? ""
        }

        let flags = parseSupportedOtpFlags(
            listObj: listObj, notificationUrl: finalNotificationUrl,
            loginIdentifier: session.email
        )
        session.availableFlags = flags
        if let active = session.activeFlag, flags.contains(active) {
            // 保留当前渠道
        } else {
            session.activeFlag = flags.first
        }
        // 仅在 /identity/list 返回有效 JSON 或已建立 identity_session Cookie 后才标记为已预热，
        // 以便对瞬时 502/网络失败允许重试。
        if listObj != nil || session.jar.find("identity_session") != nil {
            session.sessionWarmed = true
        }
    }

    /// 跟随重定向（移植参考 `sts.ts` 的 `fetchFollowingRedirects`）。
    static func fetchFollowingRedirects(
        transport: MiHttpTransport, jar: SimpleCookieJar, startUrl: String, maxHops: Int = 6
    ) async throws -> (res: MiHttpResponse, finalUrl: String) {
        guard isAllowedXiaomiHost(startUrl) else {
            throw MiAuthError.network("Blocked unexpected Xiaomi auth URL host.")
        }
        var currentUrl = startUrl
        var res = try await fetchWithJar(transport: transport, jar: jar, url: currentUrl, method: "GET")
        for _ in 0..<maxHops {
            if (300..<400).contains(res.status),
               let location = getHeader(res, "location"), !location.isEmpty {
                guard let nextUrl = resolveUrl(location, relativeTo: currentUrl) else { break }
                if !isAllowedXiaomiHost(nextUrl) { break }
                currentUrl = nextUrl
                res = try await fetchWithJar(transport: transport, jar: jar, url: currentUrl, method: "GET")
                continue
            }
            break
        }
        return (res: res, finalUrl: currentUrl)
    }

    static func parseSupportedOtpFlags(
        listObj: [String: Any]?, notificationUrl: String, loginIdentifier: String = ""
    ) -> [Int] {
        var ordered: [Int] = []
        func pushUnique(_ val: Any?) {
            if let n = numericFlag(val), !ordered.contains(n) {
                ordered.append(n)
            }
        }
        if let listObj = listObj {
            // 小米 `/identity/list` 返回 `{ flag: 4|8, option?: 4|8, options: [4, 8] }`。
            pushUnique(listObj["flag"])
            pushUnique(listObj["option"])
            if let options = listObj["options"] as? [Any] {
                for opt in options { pushUnique(opt) }
            }
        }
        if !ordered.isEmpty { return ordered }

        // `/identity/list` 返回空选项时的回退：查看 URL flag 提示或手机号形态的登录标识。
        let hint = queryItem(notificationUrl, "flag") ?? queryItem(notificationUrl, "_flag")
        if hint == "4" { return [4, 8] }
        if looksLikePhoneIdentifier(loginIdentifier) { return [4, 8] }
        return [8, 4]
    }

    private static func numericFlag(_ val: Any?) -> Int? {
        guard let val = val, !(val is NSNull) else { return nil }
        if let n = val as? NSNumber {
            let d = n.doubleValue
            if d == 4 { return 4 }
            if d == 8 { return 8 }
            return nil
        }
        if let s = val as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "4": return 4
            case "8": return 8
            default: return nil
            }
        }
        return nil
    }

    private static func buildVerifyPageUrl(_ notificationUrl: String, flag: Int) -> String {
        let suffix = flagApiSuffix(flag)
        return notificationUrl
            .replacingOccurrences(of: "/identity/authStart", with: "/identity/verify\(suffix)")
            .replacingOccurrences(of: "/fe/service/identity/authStart", with: "/fe/service/identity/verify\(suffix)")
    }

    // MARK: - 渠道探测与票据发送

    private struct ProbeResult {
        var ok: Bool
        var maskedTarget: String
        var unavailable: Bool = false
        var code: Int? = nil
        var desc: String? = nil
    }

    private static func probeOtpChannel(
        session: inout PendingAuthSession, transport: MiHttpTransport, flag: Int
    ) async -> ProbeResult {
        let suffix = flagApiSuffix(flag)
        let referer = firstNonEmpty(session.finalNotificationUrl, session.notificationUrl) ?? ACCOUNT_DOMAIN
        do {
            let probeRes = try await fetchWithJar(
                transport: transport, jar: session.jar,
                url: "\(ACCOUNT_DOMAIN)/identity/auth/verify\(suffix)?_flag=\(flag)&_json=true",
                method: "GET", headers: ["Referer": referer]
            )
            let probeObj = try parsePassportJson(probeRes, "verify\(suffix) probe")
            let hasCode = probeObj["code"] != nil && !(probeObj["code"] is NSNull)
            let codeValue = jsonNumber(probeObj["code"]) ?? 0
            let code = hasCode && codeValue.isFinite ? Int(codeValue) : 0
            let rawTarget: String?
            if flag == 4 {
                rawTarget = jsonStringOrNil(probeObj, "maskedPhone") ?? jsonStringOrNil(probeObj, "phone")
            } else {
                rawTarget = jsonStringOrNil(probeObj, "maskedEmail") ?? jsonStringOrNil(probeObj, "email")
            }
            var maskedTarget = rawTarget ?? session.channelTargets[flag] ?? ""
            if !maskedTarget.isEmpty {
                session.channelTargets[flag] = maskedTarget
            }
            if hasCode && code != 0 {
                let fallbackDesc = "Verification channel unavailable (code \(code))"
                let desc = jsonStringOrNil(probeObj, "desc")
                    ?? jsonStringOrNil(probeObj, "description")
                    ?? fallbackDesc
                return ProbeResult(
                    ok: false, maskedTarget: maskedTarget, unavailable: true,
                    code: code, desc: desc
                )
            }
            session.verifyPageUrl = buildVerifyPageUrl(referer, flag: flag)
            return ProbeResult(ok: true, maskedTarget: maskedTarget)
        } catch {
            session.verifyPageUrl = buildVerifyPageUrl(referer, flag: flag)
            return ProbeResult(ok: true, maskedTarget: session.channelTargets[flag] ?? "")
        }
    }

    private static func sendOtpTicketForFlag(
        session: inout PendingAuthSession,
        transport: MiHttpTransport,
        flag: Int,
        captchaCode: String?,
        deferCaptchaFetch: Bool
    ) async throws -> TicketAttempt {
        let probe = await probeOtpChannel(session: &session, transport: transport, flag: flag)
        if !probe.ok {
            return .failed(
                flag: flag, code: probe.code ?? -1,
                desc: probe.desc ?? "Verification channel unavailable.",
                unavailable: probe.unavailable
            )
        }

        let suffix = flagApiSuffix(flag)
        let retry = String(session.otpSendCount)
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        var sendParams: [(String, String)] = [("_dc", String(nowMs))]
        if let context = session.identityContext, !context.isEmpty {
            sendParams.append(("sid", DEFAULT_SID))
            sendParams.append(("context", context))
            sendParams.append(("mask", "0"))
            sendParams.append(("_locale", "en_US"))
        }
        let endpoint = "\(ACCOUNT_DOMAIN)/identity/auth/send\(suffix)Ticket?\(formEncode(sendParams))"

        let trimmedCaptcha = (captchaCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCaptcha.isEmpty, let otpIck = session.otpCaptchaIck, !otpIck.isEmpty {
            session.jar.setOverride(name: "ick", value: otpIck, domain: ".xiaomi.com")
        }
        let ick = !trimmedCaptcha.isEmpty ? (session.jar.find("ick") ?? "") : ""
        var form: [(String, String)] = [
            ("_flag", String(flag)),
            ("retry", retry),
            ("icode", trimmedCaptcha),
            ("_json", "true"),
        ]
        if !ick.isEmpty { form.append(("ick", ick)) }

        let referer = firstNonEmpty(session.verifyPageUrl, session.finalNotificationUrl, session.notificationUrl)
            ?? ACCOUNT_DOMAIN
        let res = try await fetchWithJar(
            transport: transport, jar: session.jar, url: endpoint, method: "POST",
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Referer": referer,
                "X-Requested-With": "XMLHttpRequest",
            ],
            body: formEncode(form)
        )
        let obj = try parsePassportJson(res, "send\(suffix)Ticket")
        let code = jsonIntOrNil(obj, "code") ?? -1

        if code == 0 {
            session.otpSendCount += 1
            session.sentFlag = flag
            session.activeFlag = flag
            session.captchaFlag = nil
            session.ticketSent = true
            session.maskedTarget = probe.maskedTarget
            session.otpCaptchaIck = nil
            return .ok(flag: flag, maskedTarget: probe.maskedTarget)
        }

        // 小米发送/重发验证码时常要求图形验证码（code 87001）。
        if code == 87001, let captchaUrlRaw = jsonStringOrNil(obj, "captchaUrl"), !captchaUrlRaw.isEmpty {
            let capUrl = absAccountUrl(captchaUrlRaw)
            guard isAllowedXiaomiHost(capUrl) else {
                throw MiAuthError.network("Blocked unexpected OTP captcha URL host.")
            }
            if deferCaptchaFetch {
                return .needsCaptcha(
                    flag: flag, maskedTarget: probe.maskedTarget, captchaUrl: capUrl,
                    referer: referer, verifyPageUrl: session.verifyPageUrl,
                    captchaImageBase64: nil, captchaIck: nil
                )
            }
            let imgRes = try await fetchWithJar(
                transport: transport, jar: session.jar, url: capUrl, method: "GET",
                headers: ["Referer": referer], responseType: .bytes
            )
            let imgBytes = imgRes.bytes ?? Data()
            let captchaIck = getHeader(imgRes, "ick") ?? session.jar.find("ick")
            session.otpCaptchaIck = captchaIck
            session.captchaFlag = flag
            if !session.ticketSent {
                session.activeFlag = flag
                session.maskedTarget = probe.maskedTarget
            }
            return .needsCaptcha(
                flag: flag, maskedTarget: probe.maskedTarget, captchaUrl: capUrl,
                referer: referer, verifyPageUrl: session.verifyPageUrl,
                captchaImageBase64: "data:image/jpeg;base64,\(MiCrypto.base64(imgBytes))",
                captchaIck: captchaIck
            )
        }

        session.otpCaptchaIck = nil
        let desc = jsonStringOrNil(obj, "desc")
            ?? jsonStringOrNil(obj, "description")
            ?? "Failed to send OTP (code \(code))"
        return .failed(flag: flag, code: code, desc: desc, unavailable: false)
    }

    // MARK: - 校验核心

    private static func formatVerifyOtpError(code: Int, obj: [String: Any]) -> String {
        let rawDesc = nonEmptyTrimmed(jsonStringOrNil(obj, "desc"))
            ?? nonEmptyTrimmed(jsonStringOrNil(obj, "description"))
            ?? ""
        if code == 70014 {
            return rawDesc.isEmpty
                ? "Incorrect or expired verification code (code 70014). Please check the code or click Resend."
                : "\(rawDesc) (code 70014)"
        }
        if code == 2 {
            return rawDesc.isEmpty
                ? "Verification code rejected or session expired (code 2). Please click Resend to request a new code, or cancel and sign in again."
                : "\(rawDesc) (code 2)"
        }
        if code == 87001 {
            return rawDesc.isEmpty
                ? "Additional captcha verification required (code 87001). Please click Resend."
                : "\(rawDesc) (code 87001)"
        }
        return rawDesc.isEmpty ? "OTP verification failed (code \(code))" : rawDesc
    }

    private static func postLoginStep2(
        transport: MiHttpTransport, jar: SimpleCookieJar, userId: String, code: String,
        step1Token: String, meta: (sign: String, qs: String, callback: String), deviceId: String
    ) async throws -> (res: MiHttpResponse, obj: [String: Any], rawText: String) {
        jar.setOverride(name: "deviceId", value: deviceId, domain: ".xiaomi.com")
        jar.setOverride(name: "step1Token", value: step1Token, domain: ".xiaomi.com")
        let form = formEncode([
            ("user", userId),
            ("code", code),
            ("_sign", meta.sign),
            ("qs", meta.qs),
            ("callback", meta.callback),
            ("trust", "true"),
            ("sid", DEFAULT_SID),
            ("_json", "true"),
            ("_locale", "en"),
        ])
        let res = try await fetchWithJar(
            transport: transport, jar: jar, url: "\(ACCOUNT_DOMAIN)/pass/loginStep2",
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: form
        )
        let rawText = stripXiaomiJsonPrefix(res.text)
        let obj = try parsePassportJson(res, "loginStep2")
        return (res: res, obj: obj, rawText: rawText)
    }

    private static func isSecuritySetupInterstitialUrl(_ url: String) -> Bool {
        let pattern = "(?:fe/service/setEmail|pass2/userinfo/start|identity/set/security/info)"
        return url.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 换取凭据阶段某一步的失败诊断信息（验证码已通过后收集，用于最终抛错时暴露真实失败点）。
    private struct VerifyFailureDiag {
        var step: String
        var code: Int
        var desc: String
    }

    private static func performVerifyOtp(
        session: inout PendingAuthSession,
        sessionId: String,
        code otpCode: String,
        transport: MiHttpTransport,
        store: AuthChallengeStore
    ) async throws -> MiCredentials {
        await warmOtpSession(&session, transport: transport)
        // 验证码校验通过后，各换凭据 attempt 的首个非零错误码（用于最终抛错时暴露真实失败点）。
        var collectedFailure: VerifyFailureDiag? = nil
        // 调试跟踪：记录 verify 后 location / confirmUrl / serviceLogin 响应等关键信息，
        // 最终失败时拼进错误 message，便于在真机界面直接看到真实跳转链（排查 70016 用）。
        var debugTrace: [String] = []

        let explicitFlag: Int?
        if let sent = session.sentFlag {
            explicitFlag = sent
        } else if session.ticketSent {
            explicitFlag = session.activeFlag ?? session.availableFlags?.first ?? 8
        } else {
            explicitFlag = nil
        }
        guard session.ticketSent, let flag = explicitFlag else {
            store.put(session, id: sessionId)
            throw MiAuthError.expired(
                "No verification code has been sent for this session yet. Please click Resend (or complete the captcha to send a code) first."
            )
        }

        let suffix = flagApiSuffix(flag)
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)
        var verifyParams: [(String, String)] = [("_dc", String(nowMs))]
        if let context = session.identityContext, !context.isEmpty {
            verifyParams.append(("_flag", String(flag)))
            verifyParams.append(("_json", "true"))
            verifyParams.append(("sid", DEFAULT_SID))
            verifyParams.append(("context", context))
            verifyParams.append(("mask", "0"))
            verifyParams.append(("_locale", "en_US"))
        }
        let endpoint = "\(ACCOUNT_DOMAIN)/identity/auth/verify\(suffix)?\(formEncode(verifyParams))"
        let trimmedCode = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let ick = session.jar.find("ick") ?? ""
        var form: [(String, String)] = [
            ("_flag", String(flag)),
            ("ticket", trimmedCode),
            ("trust", "true"),
            ("_json", "true"),
        ]
        if !ick.isEmpty { form.append(("ick", ick)) }
        let referer = firstNonEmpty(session.verifyPageUrl, session.finalNotificationUrl, session.notificationUrl) ?? ""
        var refererHeaders: [String: String] = [
            "Content-Type": "application/x-www-form-urlencoded",
            "X-Requested-With": "XMLHttpRequest",
        ]
        if !referer.isEmpty { refererHeaders["Referer"] = referer }

        let res = try await fetchWithJar(
            transport: transport, jar: session.jar, url: endpoint, method: "POST",
            headers: refererHeaders, body: formEncode(form)
        )
        let obj = try parsePassportJson(res, "verify\(suffix)")
        let code = jsonIntOrNil(obj, "code") ?? -1
        if code != 0 {
            store.put(session, id: sessionId)
            throw MiAuthError.api(code: code, message: formatVerifyOtpError(code: code, obj: obj))
        }

        var finishSts: StsResult? = nil
        let finishUrl: String
        if let location = jsonStringOrNil(obj, "location"), !location.isEmpty {
            finishUrl = absAccountUrl(location)
        } else if let context = session.identityContext, !context.isEmpty {
            finishUrl = "\(ACCOUNT_DOMAIN)/identity/result/check?sid=\(encodeURIComponent(DEFAULT_SID))&context=\(encodeURIComponent(context))&_locale=en_US"
        } else {
            finishUrl = ""
        }

        // 小米在 2026 年为 OTP 登录新增了「确认手机号/邮箱仍在使用」步骤：
        // verifyEmail / verifyPhone 返回的 location 会先落到一个带 `confirmUrl` 查询参数的
        // 中间确认页，若不跟进该 confirmUrl，认证 Cookie 不完整，后续 serviceLogin 会返回
        // 70016「登录验证失败」。此处参照 Yonsm/MiService PR #64 的做法：先 follow location
        // 拿到最终落地 URL，若其 query 含 confirmUrl 则再请求一次，完成确认步骤。
        if !finishUrl.isEmpty {
            let confirmFinalUrl = (try? await fetchFollowingRedirects(
                transport: transport, jar: session.jar, startUrl: finishUrl, maxHops: 6
            ))?.finalUrl ?? finishUrl
            debugTrace.append("verify.location=\(finishUrl)")
            debugTrace.append("verify.landing=\(confirmFinalUrl)")
            if let confirmUrl = extractConfirmUrl(from: confirmFinalUrl),
               isAllowedXiaomiHost(confirmUrl), confirmUrl != finishUrl {
                debugTrace.append("confirmUrl=\(confirmUrl)")
                // 跟进「确认手机号仍在使用」页，补齐认证 Cookie（失败不阻断主流程）。
                _ = try? await fetchWithJar(
                    transport: transport, jar: session.jar, url: confirmUrl, method: "GET"
                )
            } else {
                debugTrace.append("confirmUrl=NONE")
            }
            finishSts = try? await PassportAuth.followStsRedirectsInternal(
                transport: transport, jar: session.jar, startUrl: finishUrl,
                maxHops: 12, stopOnServiceToken: false
            )
        }

        let inlineUserId = (jsonStringOrNil(obj, "userId") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawInlinePass = (jsonStringOrNil(obj, "passToken") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let validInlinePass = isValidTokenValue(rawInlinePass) ? rawInlinePass : ""
        if !inlineUserId.isEmpty && !validInlinePass.isEmpty {
            session.jar.setOverride(name: "userId", value: inlineUserId, domain: ".xiaomi.com")
            session.jar.setOverride(name: "passToken", value: validInlinePass, domain: ".xiaomi.com")
        }

        // Attempt 0: 直接从 Auth2/end 捕获（extension-pragma ssecurity + STS serviceToken）
        if let fs = finishSts, !fs.ssecurity.isEmpty, !fs.serviceToken.isEmpty {
            let resolvedUserId = firstNonEmpty(
                fs.userId, inlineUserId, session.jar.find("userId"), session.userId
            ) ?? ""
            let resolvedPassToken = firstNonEmpty(
                fs.passToken, validInlinePass, session.jar.find("passToken")
            ) ?? ""
            let resolvedCUserId = firstNonEmpty(fs.cUserId, session.jar.find("cUserId")) ?? ""
            if !resolvedUserId.isEmpty {
                store.remove(sessionId)
                return MiCredentials(
                    userId: resolvedUserId,
                    ssecurity: fs.ssecurity,
                    serviceToken: fs.serviceToken,
                    passToken: resolvedPassToken,
                    deviceId: session.deviceId,
                    region: normalizeMiRegion(fs.region),
                    cUserId: resolvedCUserId.isEmpty ? nil : resolvedCUserId
                )
            }
        }
        // Attempt 0 未命中：记录 STS 结果，便于最终抛错时暴露「缺 ssecurity / 缺 serviceToken /
        // 缺 userId」的具体卡点（真实大陆区账号的 STS 跳转链常在此处与 sg mock 不同）。
        if collectedFailure == nil {
            let fs = finishSts
            if fs == nil {
                collectedFailure = VerifyFailureDiag(
                    step: "STS(auth/end)", code: 70001,
                    desc: "no STS result (finishUrl=\(finishUrl.isEmpty ? "empty" : finishUrl))"
                )
            } else if (fs?.ssecurity.isEmpty) ?? true {
                collectedFailure = VerifyFailureDiag(
                    step: "STS(auth/end)", code: 70002, desc: "missing ssecurity"
                )
            } else if (fs?.serviceToken.isEmpty) ?? true {
                collectedFailure = VerifyFailureDiag(
                    step: "STS(auth/end)", code: 70003,
                    desc: "missing serviceToken (region=\(fs?.region ?? ""))"
                )
            } else if (fs?.userId.isEmpty) ?? true {
                collectedFailure = VerifyFailureDiag(
                    step: "STS(auth/end)", code: 70004, desc: "missing userId"
                )
            }
        }

        let step1Token = extractHeaderOrCookie(res, session.jar, "step1Token")
        let step2Meta: (sign: String, qs: String, callback: String)?
        if let sign = jsonStringOrNil(obj, "_sign"), !sign.isEmpty,
           let qs = jsonStringOrNil(obj, "qs"), !qs.isEmpty,
           let callback = jsonStringOrNil(obj, "callback"), !callback.isEmpty {
            step2Meta = (sign: sign, qs: qs, callback: callback)
        } else {
            step2Meta = nil
        }

        // Attempt 1: Passport loginStep2 trust 绑定
        if !step1Token.isEmpty, let meta = step2Meta {
            do {
                let step2 = try await postLoginStep2(
                    transport: transport, jar: session.jar,
                    userId: firstNonEmpty(inlineUserId, session.userId, session.email) ?? session.email,
                    code: trimmedCode, step1Token: step1Token, meta: meta,
                    deviceId: session.deviceId
                )
                let loc = jsonStringOrNil(step2.obj, "location") ?? ""
                let ssec = jsonStringOrNil(step2.obj, "ssecurity") ?? ""
                if (jsonIntOrNil(step2.obj, "code") ?? -1) == 0, !loc.isEmpty, !ssec.isEmpty {
                    let creds = try await PassportAuth.exchangeAuthObject(
                        transport: transport, jar: session.jar, res: step2.res, obj: step2.obj,
                        deviceId: session.deviceId, oldPassToken: "", rawText: step2.rawText,
                        throwAuthExpired: false
                    )
                    store.remove(sessionId)
                    return creds
                }
            } catch {
                // 继续尝试后续回退路径；记录首个真实失败原因（含 MiAuthError 的错误码）。
                if collectedFailure == nil {
                    if let auth = error as? MiAuthError, case .api(let c, let m) = auth {
                        collectedFailure = VerifyFailureDiag(step: "loginStep2", code: c, desc: m)
                    } else {
                        collectedFailure = VerifyFailureDiag(
                            step: "loginStep2", code: 70010,
                            desc: "\(error.localizedDescription)"
                        )
                    }
                }
            }
        }

        // Attempt 2: 直接在受信任 CookieJar 上请求 /pass/serviceLogin
        session.jar.setOverride(name: "deviceId", value: session.deviceId, domain: ".xiaomi.com")
        // 调试：记录本次 serviceLogin 携带的完整 Cookie 头，用于排查 70016（是否因整罐
        // cookie 触发小米风控）。migpt-ultimate#1 指出 serviceLogin 可能要求「极简 cookie」。
        debugTrace.append("serviceLogin.cookies=\(session.jar.headerForHost("account.xiaomi.com"))")
        let slUrl = "\(ACCOUNT_DOMAIN)/pass/serviceLogin?sid=\(encodeURIComponent(DEFAULT_SID))"
            + "&_json=true&callback=\(encodeURIComponent(DEFAULT_STS_CALLBACK))"
            + "&d=\(encodeURIComponent(session.deviceId))"
        let slRes = try await fetchWithJar(transport: transport, jar: session.jar, url: slUrl, method: "GET")
        let slRaw = stripXiaomiJsonPrefix(slRes.text)
        let slObj = try parsePassportJson(slRes, "post-OTP serviceLogin")

        let slCode = jsonIntOrNil(slObj, "code") ?? -1
        let slLocation = jsonStringOrNil(slObj, "location") ?? ""
        let slSsecurity = jsonStringOrNil(slObj, "ssecurity") ?? ""
        if slCode == 0 && !slLocation.isEmpty && !slSsecurity.isEmpty {
            let creds = try await PassportAuth.exchangeAuthObject(
                transport: transport, jar: session.jar, res: slRes, obj: slObj,
                deviceId: session.deviceId, oldPassToken: "", rawText: slRaw,
                throwAuthExpired: false
            )
            store.remove(sessionId)
            return creds
        }
        // Attempt 2 未命中：serviceLogin 返回明确非零码（如 70016「登录验证失败」）是服务端
        // 最明确的拒绝信号，优先级高于 Attempt 0 的 STS 缺失诊断，故总是覆盖。
        if slCode != 0 {
            let slDesc = jsonStringOrNil(slObj, "desc") ?? jsonStringOrNil(slObj, "description") ?? ""
            collectedFailure = VerifyFailureDiag(step: "serviceLogin", code: slCode, desc: slDesc)
            debugTrace.append("serviceLogin.code=\(slCode) location=\(slLocation) desc=\(slDesc)")
        }

        // Attempt 3: 用 slObj 的新 triplet 重新请求 /pass/serviceLoginAuth2
        let freshSign = jsonStringOrNil(slObj, "_sign") ?? ""
        let freshQs = jsonStringOrNil(slObj, "qs") ?? "?sid=\(DEFAULT_SID)&_json=true"
        let freshCallback = jsonStringOrNil(slObj, "callback") ?? DEFAULT_STS_CALLBACK
        var authForm: [(String, String)] = [
            ("sid", DEFAULT_SID),
            ("hash", session.passwordHash),
            ("callback", freshCallback),
            ("qs", freshQs),
            ("user", session.email),
            ("_json", "true"),
            ("_locale", "en"),
        ]
        if !freshSign.isEmpty { authForm.append(("_sign", freshSign)) }
        let authRes = try await fetchWithJar(
            transport: transport, jar: session.jar, url: "\(ACCOUNT_DOMAIN)/pass/serviceLoginAuth2",
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: formEncode(authForm)
        )
        let authRaw = stripXiaomiJsonPrefix(authRes.text)
        let authObj = try parsePassportJson(authRes, "post-OTP serviceLoginAuth2")
        let authCode = jsonIntOrNil(authObj, "code") ?? -1

        let authLocation = jsonStringOrNil(authObj, "location") ?? ""
        let authSsecurity = jsonStringOrNil(authObj, "ssecurity") ?? ""
        if authCode == 0 && !authLocation.isEmpty && !authSsecurity.isEmpty {
            let creds = try await PassportAuth.exchangeAuthObject(
                transport: transport, jar: session.jar, res: authRes, obj: authObj,
                deviceId: session.deviceId, oldPassToken: "", rawText: authRaw,
                throwAuthExpired: false
            )
            store.remove(sessionId)
            return creds
        }
        // Attempt 3 未命中：serviceLoginAuth2 返回明确非零码同样是服务端拒绝信号，覆盖 STS 诊断。
        if authCode != 0 {
            let aDesc = jsonStringOrNil(authObj, "desc") ?? jsonStringOrNil(authObj, "description") ?? ""
            collectedFailure = VerifyFailureDiag(step: "serviceLoginAuth2", code: authCode, desc: aDesc)
        }

        // Attempt 4: 若存在有效的 passToken Cookie，直接刷新会话
        let passToken = session.jar.find("passToken") ?? ""
        let userId = firstNonEmpty(inlineUserId, session.jar.find("userId"), session.userId) ?? ""
        if !passToken.isEmpty && !userId.isEmpty {
            let creds = try await PassportAuth.refreshSession(
                MiCredentials(
                    userId: userId, ssecurity: "", serviceToken: "",
                    passToken: passToken, deviceId: session.deviceId, region: "", cUserId: nil
                ),
                transport: transport
            )
            store.remove(sessionId)
            return creds
        }

        store.remove(sessionId)
        if isSecuritySetupInterstitialUrl(finishUrl)
            || (finishSts.map { isSecuritySetupInterstitialUrl($0.finalUrl) } ?? false) {
            throw MiAuthError.api(
                code: -1,
                message: "Xiaomi requires completing account security setup (such as binding a recovery email) before signing in. Please sign in once at account.xiaomi.com, finish the prompt, and then sign in here again."
            )
        }
        // 验证码已校验成功（code == 0），但换取凭据（STS / loginStep2 / serviceLogin /
        // serviceLoginAuth2 / refresh）全部失败。这里绝不能吞掉真实原因：参考实现（otp.ts）
        // 直接抛带 `authCode` 与 desc 的普通错误以暴露失败点；旧版把 `code == 0` 单列并映射成
        // `.expired`，导致真实错误码被掩盖、界面一律显示「登录已过期」，无法定位。
        // 因此改为：优先回传 STS/各 attempt 捕获到的首个非零错误码与描述；无任何有效错误码时才
        // 回退为「验证通过但未完成」的过期提示。
        if let diag = collectedFailure, diag.code > 0 {
            let trace = debugTrace.isEmpty ? "" : " | " + debugTrace.joined(separator: " ; ")
            throw MiAuthError.api(
                code: diag.code,
                message: "OTP verified, but final login failed at step \(diag.step) (code \(diag.code)\(diag.desc.isEmpty ? "" : ": \(diag.desc)")). Please try signing in again.\(trace)"
            )
        }
        let finalDesc = jsonStringOrNil(authObj, "desc") ?? jsonStringOrNil(authObj, "description") ?? ""
        if authCode > 0 {
            throw MiAuthError.api(
                code: authCode,
                message: "OTP verified, but final login returned code \(authCode) (\(finalDesc)). Please try signing in again."
            )
        }
        // authCode == 0 且没有任何环节返回非零错误码：属于流程未完成（缺 location/ssecurity 或
        // STS 未下发 serviceToken），确实无可用错误码可上报，此时才回退为过期提示。
        throw MiAuthError.expired(
            "OTP verified, but final login did not complete (no STS serviceToken obtained). Please try signing in again."
        )
    }

    // MARK: - JSON / URL 小工具

    private static func jsonStringOrNil(_ obj: [String: Any], _ key: String) -> String? {
        guard let value = obj[key], !(value is NSNull) else { return nil }
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return "\(value)"
    }

    private static func jsonIntOrNil(_ obj: [String: Any], _ key: String) -> Int? {
        guard let value = obj[key], !(value is NSNull) else { return nil }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func jsonNumber(_ value: Any?) -> Double? {
        guard let value = value, !(value is NSNull) else { return nil }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func nonEmptyTrimmed(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        for v in values {
            if let v = v, !v.isEmpty { return v }
        }
        return nil
    }

    private static func queryItem(_ url: String, _ name: String) -> String? {
        guard let comps = URLComponents(string: url) else { return nil }
        return comps.queryItems?.first(where: { $0.name == name })?.value
    }

    /// 从「确认手机号仍在使用」中间页的落地 URL 中提取 `confirmUrl` 查询参数。
    /// 返回的可能是相对路径，统一按 account 域拼成绝对地址；无法解析或为空时返回 nil。
    private static func extractConfirmUrl(from finalUrl: String) -> String? {
        guard let raw = queryItem(finalUrl, "confirmUrl"), !raw.isEmpty else { return nil }
        let decoded = raw.removingPercentEncoding ?? raw
        if decoded.hasPrefix("http://") || decoded.hasPrefix("https://") {
            return decoded
        }
        return absAccountUrl(decoded)
    }
}
