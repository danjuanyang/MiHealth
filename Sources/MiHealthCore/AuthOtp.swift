import Foundation

/// 与原项目 `miclient/auth/otp.ts` 对应：邮箱 / 手机短信二次验证的完整流程。

public func flagToChannel(_ flag: OtpFlag) -> OtpChannel {
    flag == .phone ? .phone : .email
}

public func channelToFlag(_ channel: OtpChannel) -> OtpFlag {
    channel == .phone ? .phone : .email
}

func flagApiSuffix(_ flag: OtpFlag) -> String {
    flag == .phone ? "Phone" : "Email"
}

private nonisolated(unsafe) let phoneIdentifierRegex: NSRegularExpression? = {
    // 与原版 `/^\+?[\d][\d\s-]{6,18}$/` 等价；用 \A \z 锚定，避免 ICU 的 `$` 匹配末尾换行。
    try? NSRegularExpression(pattern: "\\A\\+?[0-9][0-9\\s-]{6,18}\\z")
}()

private nonisolated(unsafe) let securitySetupRegex: NSRegularExpression? = {
    try? NSRegularExpression(
        pattern: "/(?:fe/service/setEmail|pass2/userinfo/start|identity/set/security/info)",
        options: [.caseInsensitive]
    )
}()

public func looksLikePhoneIdentifier(_ identifier: String) -> Bool {
    let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.contains("@") { return false }
    let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
    return phoneIdentifierRegex?.firstMatch(in: trimmed, options: [], range: range) != nil
}

public func isSecuritySetupInterstitialUrl(_ url: String) -> Bool {
    let range = NSRange(url.startIndex..<url.endIndex, in: url)
    return securitySetupRegex?.firstMatch(in: url, options: [], range: range) != nil
}

/// 解析 `/identity/list` 支持的验证通道；小米偏好的 `flag` 排第一。
public func parseSupportedOtpFlags(
    _ listObj: MiJSON?,
    _ notificationUrl: String,
    _ loginIdentifier: String = ""
) -> [OtpFlag] {
    var ordered: [OtpFlag] = []

    func pushUnique(_ value: MiJSON?) {
        guard let value else { return }
        let n = value.jsNumber()
        let candidate: OtpFlag? = n == 4 ? .phone : (n == 8 ? .email : nil)
        guard let flag = candidate, !ordered.contains(flag) else { return }
        ordered.append(flag)
    }

    if let listObj, case .object = listObj {
        pushUnique(listObj.value(forKey: "flag"))
        pushUnique(listObj.value(forKey: "option"))
        if let options = listObj.value(forKey: "options"), case .array(let items) = options {
            for item in items { pushUnique(item) }
        }
    }

    if !ordered.isEmpty { return ordered }

    // `/identity/list` 返回空选项时的兜底：看 URL 提示或登录标识是否为手机号，优先尝试短信。
    if let parsed = MiURL.parse(notificationUrl) {
        let hint = parsed.queryValue("flag") ?? parsed.queryValue("_flag")
        if hint == "4" { return [.phone, .email] }
    }
    if looksLikePhoneIdentifier(loginIdentifier) { return [.phone, .email] }
    return [.email, .phone]
}

/// 把 `authStart` 地址改写成对应通道的验证页地址（只替换第一处，与 `String.replace` 一致）。
public func buildVerifyPageUrl(_ notificationUrl: String, _ flag: OtpFlag) -> String {
    let suffix = flagApiSuffix(flag)
    let first = replacingFirstOccurrence(
        in: notificationUrl,
        of: "/identity/authStart",
        with: "/identity/verify\(suffix)"
    )
    return replacingFirstOccurrence(
        in: first,
        of: "/fe/service/identity/authStart",
        with: "/fe/service/identity/verify\(suffix)"
    )
}

private func replacingFirstOccurrence(in text: String, of target: String, with replacement: String) -> String {
    guard let range = text.range(of: target) else { return text }
    return text.replacingCharacters(in: range, with: replacement)
}

private func trimmedText(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

// MARK: - 会话预热

/// 建立 `identity_session` 并探测可用通道。
///
/// 关键约束：`identity_session` 建立后**不能**再请求 `/identity/list`——那会轮换 Cookie 并让已下发的验证码失效。
func warmOtpSession(_ session: PendingSession, _ transport: any MiHttpTransport) async {
    guard let notificationUrl = session.notificationUrl, !notificationUrl.isEmpty else { return }
    if session.sessionWarmed == true { return }

    var finalNotificationUrl = notificationUrl
    do {
        let started = try await fetchFollowingRedirects(transport, session.jar, notificationUrl, 6)
        finalNotificationUrl = started.finalUrl.isEmpty ? notificationUrl : started.finalUrl
    } catch {
        // 继续使用原始地址
    }
    session.finalNotificationUrl = finalNotificationUrl

    var listObj: MiJSON?
    do {
        guard let base = MiURL.parse(finalNotificationUrl) else {
            throw AuthError.message("Invalid URL: \(finalNotificationUrl)")
        }
        var params = MiFormParams.parse(query: base.query ?? "")
        if !params.has("sid") { params.set("sid", AuthConstants.defaultSid) }
        if !params.has("_locale") { params.set("_locale", "en_US") }
        session.identityContext = params.get("context") ?? ""

        let listUrl = base.settingPath("/identity/list").settingSearchParams(params).absoluteString()
        guard isAllowedXiaomiHost(listUrl) else {
            throw AuthError.message("Blocked unexpected identity/list host.")
        }
        let listRes = try await fetchWithJar(
            transport,
            session.jar,
            listUrl,
            method: "GET",
            headers: ["Referer": finalNotificationUrl]
        )
        do {
            listObj = try AuthConstants.parsePassportJson(listRes, "identity/list")
        } catch {
            listObj = nil
        }
    } catch {
        session.identityContext = MiURL.parse(finalNotificationUrl)?.queryValue("context") ?? ""
    }

    let flags = parseSupportedOtpFlags(listObj, finalNotificationUrl, session.email)
    session.availableFlags = flags
    if let active = session.activeFlag, flags.contains(active) {
        // 保持现有通道
    } else {
        session.activeFlag = flags.first
    }
    if session.channelTargets == nil { session.channelTargets = [:] }
    // 只有 `/identity/list` 返回了合法 JSON、或确实拿到了 `identity_session` 才算预热完成，
    // 否则允许在 502 / 网络抖动后重试。
    if listObj != nil || session.jar.find("identity_session") != nil {
        session.sessionWarmed = true
    }
}

// MARK: - 通道探测与下发

struct OtpProbeResult: Sendable {
    var ok: Bool
    var maskedTarget: String
    var unavailable: Bool?
    var code: Double?
    var desc: String?
}

private func probeOtpChannel(
    _ session: PendingSession,
    _ transport: any MiHttpTransport,
    _ flag: OtpFlag
) async throws -> OtpProbeResult {
    let suffix = flagApiSuffix(flag)
    let referer = session.finalNotificationUrl ?? session.notificationUrl ?? AuthConstants.accountDomain
    do {
        let probeRes = try await fetchWithJar(
            transport,
            session.jar,
            "\(AuthConstants.accountDomain)/identity/auth/verify\(suffix)?_flag=\(flag.rawValue)&_json=true",
            method: "GET",
            headers: ["Referer": referer]
        )
        let probeObj = try AuthConstants.parsePassportJson(probeRes, "verify\(suffix) probe")
        let codeValue = probeObj.value(forKey: "code")
        let hasCode = codeValue != nil
        let code = hasCode ? (codeValue?.jsNumber() ?? 0) : 0

        let rawTarget: MiJSON?
        if flag == .phone {
            rawTarget = probeObj.value(forKey: "maskedPhone") ?? probeObj.value(forKey: "phone")
        } else {
            rawTarget = probeObj.value(forKey: "maskedEmail") ?? probeObj.value(forKey: "email")
        }
        let maskedTarget: String
        if let rawTarget, rawTarget.isTruthy {
            maskedTarget = rawTarget.jsString()
        } else {
            maskedTarget = session.channelTargets?[flag] ?? ""
        }
        if !maskedTarget.isEmpty {
            var targets = session.channelTargets ?? [:]
            targets[flag] = maskedTarget
            session.channelTargets = targets
        }
        if hasCode, code != 0 {
            return OtpProbeResult(
                ok: false,
                maskedTarget: maskedTarget,
                unavailable: true,
                code: code,
                desc: probeObj.value(forKey: "desc")?.jsString()
                    ?? probeObj.value(forKey: "description")?.jsString()
                    ?? "Verification channel unavailable (code \(JsNumber.toString(code)))"
            )
        }
        session.verifyPageUrl = buildVerifyPageUrl(referer, flag)
        return OtpProbeResult(ok: true, maskedTarget: maskedTarget)
    } catch {
        session.verifyPageUrl = buildVerifyPageUrl(referer, flag)
        return OtpProbeResult(ok: true, maskedTarget: session.channelTargets?[flag] ?? "")
    }
}

enum SendTicketOutcome: Sendable {
    case ok(flag: OtpFlag, maskedTarget: String)
    case needsCaptcha(
        flag: OtpFlag,
        maskedTarget: String,
        captchaUrl: String?,
        referer: String,
        verifyPageUrl: String?,
        captchaImageBase64: String?,
        captchaIck: String?
    )
    case failed(flag: OtpFlag, unavailable: Bool, code: Double, desc: String)
}

private func sendOtpTicketForFlag(
    _ session: PendingSession,
    _ transport: any MiHttpTransport,
    _ flag: OtpFlag,
    _ captchaCode: String?,
    _ deferCaptchaFetch: Bool
) async throws -> SendTicketOutcome {
    let probe = try await probeOtpChannel(session, transport, flag)
    if !probe.ok {
        return .failed(
            flag: flag,
            unavailable: probe.unavailable ?? false,
            code: probe.code ?? -1,
            desc: probe.desc ?? "Verification channel unavailable."
        )
    }

    let suffix = flagApiSuffix(flag)
    let retry = String(session.otpSendCount ?? 0)
    var sendParams = MiFormParams([("_dc", String(AuthHooks.nowMs()))])
    if let context = session.identityContext, !context.isEmpty {
        sendParams.set("sid", AuthConstants.defaultSid)
        sendParams.set("context", context)
        sendParams.set("mask", "0")
        sendParams.set("_locale", "en_US")
    }
    let endpoint = "\(AuthConstants.accountDomain)/identity/auth/send\(suffix)Ticket?\(sendParams.toString())"

    let trimmedCaptcha = trimmedText(captchaCode ?? "")
    if !trimmedCaptcha.isEmpty, let otpCaptchaIck = session.otpCaptchaIck, !otpCaptchaIck.isEmpty {
        session.jar.setOverride("ick", otpCaptchaIck, ".xiaomi.com")
    }
    let ick = trimmedCaptcha.isEmpty ? "" : (session.jar.find("ick") ?? "")
    var form = MiFormParams([
        ("_flag", String(flag.rawValue)),
        ("retry", retry),
        ("icode", trimmedCaptcha),
        ("_json", "true"),
    ])
    if !ick.isEmpty { form.set("ick", ick) }

    let referer = session.verifyPageUrl
        ?? session.finalNotificationUrl
        ?? session.notificationUrl
        ?? AuthConstants.accountDomain
    let res = try await fetchWithJar(
        transport,
        session.jar,
        endpoint,
        method: "POST",
        headers: [
            "Content-Type": "application/x-www-form-urlencoded",
            "Referer": referer,
            "X-Requested-With": "XMLHttpRequest",
        ],
        body: form.toString()
    )
    let obj = try AuthConstants.parsePassportJson(res, "send\(suffix)Ticket")
    let code = obj.number(forKey: "code", fallback: -1)

    if code == 0 {
        session.otpSendCount = (session.otpSendCount ?? 0) + 1
        session.sentFlag = flag
        session.activeFlag = flag
        session.captchaFlag = nil
        session.ticketSent = true
        session.maskedTarget = probe.maskedTarget
        session.otpCaptchaIck = nil
        return .ok(flag: flag, maskedTarget: probe.maskedTarget)
    }

    // 小米经常在下发短信 / 重发票据前要求图形验证码（code 87001）。
    if code == 87001, obj.isTruthy(forKey: "captchaUrl") {
        let capUrl = AuthConstants.absAccountUrl(obj.value(forKey: "captchaUrl")?.jsString() ?? "")
        guard isAllowedXiaomiHost(capUrl) else {
            throw AuthError.message("Blocked unexpected OTP captcha URL host.")
        }
        if deferCaptchaFetch {
            return .needsCaptcha(
                flag: flag,
                maskedTarget: probe.maskedTarget,
                captchaUrl: capUrl,
                referer: referer,
                verifyPageUrl: session.verifyPageUrl,
                captchaImageBase64: nil,
                captchaIck: nil
            )
        }
        let imgRes = try await fetchWithJar(
            transport,
            session.jar,
            capUrl,
            method: "GET",
            responseType: "bytes",
            headers: ["Referer": referer]
        )
        let imgBytes = imgRes.bytes ?? []
        let captchaIck = authGetHeader(imgRes, "ick") ?? session.jar.find("ick")
        session.otpCaptchaIck = captchaIck
        session.captchaFlag = flag
        if session.ticketSent != true {
            session.activeFlag = flag
            session.maskedTarget = probe.maskedTarget
        }
        return .needsCaptcha(
            flag: flag,
            maskedTarget: probe.maskedTarget,
            captchaUrl: nil,
            referer: referer,
            verifyPageUrl: session.verifyPageUrl,
            captchaImageBase64: "data:image/jpeg;base64,\(XiaomiCrypto.base64(imgBytes))",
            captchaIck: captchaIck
        )
    }

    session.otpCaptchaIck = nil
    let desc = obj.value(forKey: "desc")?.jsString()
        ?? obj.value(forKey: "description")?.jsString()
        ?? "Failed to send OTP (code \(JsNumber.toString(code)))"
    return .failed(flag: flag, unavailable: false, code: code, desc: desc)
}

// MARK: - 提示文案

public func formatOtpSentMessage(_ channel: OtpChannel, _ maskedTarget: String) -> String {
    if channel == .phone {
        return maskedTarget.isEmpty
            ? "SMS verification code sent to your Mi account phone. Enter the 6-digit code below."
            : "SMS verification code sent to \(maskedTarget). Enter the 6-digit code below."
    }
    return maskedTarget.isEmpty
        ? "Verification code sent to your Mi account email. Enter the 6-digit code below."
        : "Verification code sent to \(maskedTarget). Enter the 6-digit code below."
}

public func formatOtpCaptchaMessage(_ channel: OtpChannel, _ maskedTarget: String) -> String {
    let channelName = channel == .phone ? "SMS" : "email"
    return maskedTarget.isEmpty
        ? "Enter the captcha below to send the \(channelName) verification code."
        : "Enter the captcha below to send the \(channelName) code to \(maskedTarget)."
}

// MARK: - 发送验证码

private struct CaptchaFallback {
    var flag: OtpFlag
    var maskedTarget: String
    var captchaUrl: String?
    var referer: String
    var verifyPageUrl: String?
    var captchaImageBase64: String?
    var captchaIck: String?
}

public func sendEmailOtp(
    _ challengeId: String,
    _ transportOverride: (any MiHttpTransport)? = nil,
    _ options: SendOtpOptions = SendOtpOptions()
) async throws -> SendOtpResult {
    let store: any AuthChallengeStore = options.store ?? defaultAuthChallengeStore
    guard let session = store.get(challengeId),
          let notificationUrl = session.notificationUrl, !notificationUrl.isEmpty,
          session.ownerId == options.ownerId else {
        throw AuthError.message("Verification session expired. Please sign in again.")
    }
    let transport: any MiHttpTransport = transportOverride ?? session.transport

    await warmOtpSession(session, transport)
    let availableFlags: [OtpFlag] = {
        if let flags = session.availableFlags, !flags.isEmpty { return flags }
        return [.email, .phone]
    }()

    let candidates: [OtpFlag]
    if let channel = options.channel {
        candidates = [channelToFlag(channel)]
    } else if options.allowChannelFallback {
        candidates = availableFlags
    } else {
        let hasCaptchaCode = !(options.captchaCode ?? "").isEmpty
        if hasCaptchaCode, let captchaFlag = session.captchaFlag {
            candidates = [captchaFlag]
        } else {
            candidates = [session.activeFlag ?? availableFlags[0]]
        }
    }

    var captchaFallback: CaptchaFallback?
    var lastError = "Failed to send verification code."

    for (index, flag) in candidates.enumerated() {
        // 还有回退通道时先不下载验证码图片：尝试下一个通道绝不能消耗/作废第一个通道的 `ick`。
        let deferCaptchaFetch = options.allowChannelFallback
            && (index < candidates.count - 1 || captchaFallback != nil)
        let attempt = try await sendOtpTicketForFlag(
            session,
            transport,
            flag,
            options.captchaCode,
            deferCaptchaFetch
        )

        switch attempt {
        case .ok(_, let maskedTarget):
            let remainingFlags = session.availableFlags ?? availableFlags
            let availableChannels = remainingFlags.map(flagToChannel)
            let channel = flagToChannel(flag)
            return SendOtpResult(
                channel: channel,
                availableChannels: availableChannels,
                maskedTarget: maskedTarget,
                sent: true,
                message: formatOtpSentMessage(channel, maskedTarget)
            )

        case .needsCaptcha(let f, let maskedTarget, let captchaUrl, let referer,
                           let verifyPageUrl, let captchaImageBase64, let captchaIck):
            if captchaFallback == nil {
                captchaFallback = CaptchaFallback(
                    flag: f,
                    maskedTarget: maskedTarget,
                    captchaUrl: captchaUrl,
                    referer: referer,
                    verifyPageUrl: verifyPageUrl,
                    captchaImageBase64: captchaImageBase64,
                    captchaIck: captchaIck
                )
            }

        case .failed(_, let unavailable, let code, let desc):
            lastError = desc
            let channelUnusable = unavailable || code == 66108
            if channelUnusable, let flags = session.availableFlags, flags.count > 1 {
                session.availableFlags = flags.filter { $0 != flag }
            }
        }

        // 未开启通道回退时，遇到验证码要求就停在这里（不再尝试后面的候选通道）。
        if case .needsCaptcha = attempt, !options.allowChannelFallback { break }
    }

    if let fallback = captchaFallback {
        var captchaImageBase64 = fallback.captchaImageBase64
        var captchaIck = fallback.captchaIck
        if let verifyPageUrl = fallback.verifyPageUrl, !verifyPageUrl.isEmpty {
            session.verifyPageUrl = verifyPageUrl
        }
        if captchaImageBase64 == nil, let captchaUrl = fallback.captchaUrl {
            let imgRes = try await fetchWithJar(
                transport,
                session.jar,
                captchaUrl,
                method: "GET",
                responseType: "bytes",
                headers: ["Referer": fallback.referer]
            )
            let imgBytes = imgRes.bytes ?? []
            captchaIck = authGetHeader(imgRes, "ick") ?? session.jar.find("ick")
            captchaImageBase64 = "data:image/jpeg;base64,\(XiaomiCrypto.base64(imgBytes))"
        }
        session.captchaFlag = fallback.flag
        if session.ticketSent != true {
            session.activeFlag = fallback.flag
            session.maskedTarget = fallback.maskedTarget
        }
        session.otpCaptchaIck = captchaIck
        let remainingFlags = session.availableFlags ?? availableFlags
        let availableChannels = remainingFlags.map(flagToChannel)
        let channel = flagToChannel(fallback.flag)
        return SendOtpResult(
            channel: channel,
            availableChannels: availableChannels,
            maskedTarget: fallback.maskedTarget,
            sent: false,
            captchaImageBase64: captchaImageBase64,
            otpSendNeedsCaptcha: true,
            message: formatOtpCaptchaMessage(channel, fallback.maskedTarget)
        )
    }

    throw AuthError.message(lastError)
}

/// `sendEmailOtp` 的别名，支持邮箱与手机短信两种通道。
public func sendOtp(
    _ challengeId: String,
    _ transportOverride: (any MiHttpTransport)? = nil,
    _ options: SendOtpOptions = SendOtpOptions()
) async throws -> SendOtpResult {
    try await sendEmailOtp(challengeId, transportOverride, options)
}

// MARK: - 校验验证码

private func postLoginStep2(
    _ transport: any MiHttpTransport,
    _ jar: SimpleCookieJar,
    _ userId: String,
    _ code: String,
    _ step1Token: String,
    _ meta: AuthMeta,
    _ deviceId: String
) async throws -> (res: MiHttpResponse, obj: MiJSON, rawText: String) {
    jar.setOverride("deviceId", deviceId, ".xiaomi.com")
    jar.setOverride("step1Token", step1Token, ".xiaomi.com")
    let form = MiFormParams([
        ("user", userId),
        ("code", code),
        ("_sign", meta.sign),
        ("qs", meta.qs),
        ("callback", meta.callback),
        ("trust", "true"),
        ("sid", AuthConstants.defaultSid),
        ("_json", "true"),
        ("_locale", "en"),
    ])
    let res = try await fetchWithJar(
        transport,
        jar,
        "\(AuthConstants.accountDomain)/pass/loginStep2",
        method: "POST",
        headers: ["Content-Type": "application/x-www-form-urlencoded"],
        body: form.toString()
    )
    let rawText = AuthConstants.stripXiaomiJsonPrefix(res.text)
    let obj = try AuthConstants.parsePassportJson(res, "loginStep2")
    return (res, obj, rawText)
}

public func formatVerifyOtpError(_ code: Double, _ obj: MiJSON) -> String {
    var rawDesc = ""
    if let value = obj.value(forKey: "desc"), case .string(let s) = value, !trimmedText(s).isEmpty {
        rawDesc = trimmedText(s)
    } else if let value = obj.value(forKey: "description"), case .string(let s) = value,
              !trimmedText(s).isEmpty {
        rawDesc = trimmedText(s)
    }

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
    return rawDesc.isEmpty ? "OTP verification failed (code \(JsNumber.toString(code)))" : rawDesc
}

public func verifyEmailOtp(
    _ challengeId: String,
    _ otpCode: String,
    _ transportOverride: (any MiHttpTransport)? = nil,
    _ options: AuthSessionScopeOptions = AuthSessionScopeOptions()
) async throws -> MiCredentials {
    let store: any AuthChallengeStore = options.store ?? defaultAuthChallengeStore
    guard let session = store.get(challengeId),
          let notificationUrl = session.notificationUrl, !notificationUrl.isEmpty,
          session.ownerId == options.ownerId else {
        throw AuthError.message("Verification session expired. Please sign in again.")
    }
    let transport: any MiHttpTransport = transportOverride ?? session.transport

    await warmOtpSession(session, transport)
    let ticketSent = session.ticketSent == true
    let chosenFlag: OtpFlag? = session.sentFlag ?? (ticketSent
        ? (session.activeFlag ?? session.availableFlags?.first ?? .email)
        : nil)
    guard ticketSent, let flag = chosenFlag else {
        throw AuthError.message(
            "No verification code has been sent for this session yet. Please click Resend (or complete the captcha to send a code) first."
        )
    }

    let suffix = flagApiSuffix(flag)
    var verifyParams = MiFormParams([("_dc", String(AuthHooks.nowMs()))])
    if let context = session.identityContext, !context.isEmpty {
        verifyParams.set("_flag", String(flag.rawValue))
        verifyParams.set("_json", "true")
        verifyParams.set("sid", AuthConstants.defaultSid)
        verifyParams.set("context", context)
        verifyParams.set("mask", "0")
        verifyParams.set("_locale", "en_US")
    }
    let endpoint = "\(AuthConstants.accountDomain)/identity/auth/verify\(suffix)?\(verifyParams.toString())"
    let trimmedCode = trimmedText(otpCode)
    let ick = session.jar.find("ick") ?? ""
    var form = MiFormParams([
        ("_flag", String(flag.rawValue)),
        ("ticket", trimmedCode),
        ("trust", "true"),
        ("_json", "true"),
    ])
    if !ick.isEmpty { form.set("ick", ick) }

    let referer = session.verifyPageUrl ?? session.finalNotificationUrl ?? session.notificationUrl
    var headers = [
        "Content-Type": "application/x-www-form-urlencoded",
        "X-Requested-With": "XMLHttpRequest",
    ]
    if let referer { headers["Referer"] = referer }
    let res = try await fetchWithJar(
        transport,
        session.jar,
        endpoint,
        method: "POST",
        headers: headers,
        body: form.toString()
    )
    let obj = try AuthConstants.parsePassportJson(res, "verify\(suffix)")
    let code = obj.number(forKey: "code", fallback: -1)
    if code != 0 {
        throw AuthError.message(formatVerifyOtpError(code, obj))
    }

    var finishSts: StsRedirectResult?
    let finishUrl: String
    if obj.isTruthy(forKey: "location") {
        finishUrl = AuthConstants.absAccountUrl(obj.value(forKey: "location")?.jsString() ?? "")
    } else if let context = session.identityContext, !context.isEmpty {
        finishUrl = "\(AuthConstants.accountDomain)/identity/result/check"
            + "?sid=\(JsEncoding.encodeURIComponent(AuthConstants.defaultSid))"
            + "&context=\(JsEncoding.encodeURIComponent(context))"
            + "&_locale=en_US"
    } else {
        finishUrl = ""
    }

    if !finishUrl.isEmpty {
        do {
            finishSts = try await followStsRedirects(transport, session.jar, finishUrl, 12, false)
        } catch {
            // 继续走后续兜底尝试
        }
    }

    let inlineUserId = obj.isTruthy(forKey: "userId")
        ? trimmedText(obj.value(forKey: "userId")?.jsString() ?? "")
        : ""
    let rawInlinePass = obj.isTruthy(forKey: "passToken")
        ? trimmedText(obj.value(forKey: "passToken")?.jsString() ?? "")
        : ""
    let validInlinePass = AuthConstants.isValidTokenValue(rawInlinePass) ? rawInlinePass : ""
    if !inlineUserId.isEmpty, !validInlinePass.isEmpty {
        session.jar.setOverride("userId", inlineUserId, ".xiaomi.com")
        session.jar.setOverride("passToken", validInlinePass, ".xiaomi.com")
    }

    // 尝试 0：Auth2/end 直接给出 extension-pragma ssecurity + STS serviceToken。
    if let finishSts, !finishSts.ssecurity.isEmpty, !finishSts.serviceToken.isEmpty {
        let resolvedUserId = firstNonEmpty(
            finishSts.userId,
            inlineUserId,
            session.jar.find("userId") ?? "",
            session.userId ?? ""
        )
        let resolvedPassToken = firstNonEmpty(
            finishSts.passToken,
            validInlinePass,
            session.jar.find("passToken") ?? ""
        )
        let resolvedCUserId = firstNonEmpty(finishSts.cUserId, session.jar.find("cUserId") ?? "")
        if !resolvedUserId.isEmpty {
            store.delete(challengeId)
            return MiCredentials(
                userId: resolvedUserId,
                ssecurity: finishSts.ssecurity,
                serviceToken: finishSts.serviceToken,
                passToken: resolvedPassToken,
                deviceId: session.deviceId,
                region: normalizeMiRegion(finishSts.region),
                cUserId: resolvedCUserId
            )
        }
    }

    let step1Token = extractHeaderOrCookie(res, session.jar, "step1Token")
    let step2Meta: AuthMeta? = (obj.isTruthy(forKey: "_sign")
        && obj.isTruthy(forKey: "qs")
        && obj.isTruthy(forKey: "callback"))
        ? AuthMeta(
            sign: obj.value(forKey: "_sign")?.jsString() ?? "",
            qs: obj.value(forKey: "qs")?.jsString() ?? "",
            callback: obj.value(forKey: "callback")?.jsString() ?? ""
        )
        : nil

    // 尝试 1：Passport loginStep2 信任绑定。
    if !step1Token.isEmpty, let step2Meta {
        do {
            let step2User = firstNonEmpty(inlineUserId, session.userId ?? "", session.email)
            let step2 = try await postLoginStep2(
                transport,
                session.jar,
                step2User,
                trimmedCode,
                step1Token,
                step2Meta,
                session.deviceId
            )
            if step2.obj.number(forKey: "code", fallback: -1) == 0,
               step2.obj.isTruthy(forKey: "location"),
               step2.obj.isTruthy(forKey: "ssecurity") {
                let creds = try await exchangeAuthObject(
                    transport,
                    session.jar,
                    step2.res,
                    step2.obj,
                    session.deviceId,
                    "",
                    step2.rawText
                )
                store.delete(challengeId)
                return creds
            }
        } catch {
            // 落到后续兜底
        }
    }

    // 尝试 2：直接在已建立信任的 Cookie 罐上请求 /pass/serviceLogin。
    session.jar.setOverride("deviceId", session.deviceId, ".xiaomi.com")
    let slUrl = "\(AuthConstants.accountDomain)/pass/serviceLogin"
        + "?sid=\(JsEncoding.encodeURIComponent(AuthConstants.defaultSid))"
        + "&_json=true"
        + "&callback=\(JsEncoding.encodeURIComponent(AuthConstants.defaultStsCallback))"
        + "&d=\(JsEncoding.encodeURIComponent(session.deviceId))"
    let slRes = try await fetchWithJar(transport, session.jar, slUrl, method: "GET")
    let slRaw = AuthConstants.stripXiaomiJsonPrefix(slRes.text)
    let slObj = try AuthConstants.parsePassportJson(slRes, "post-OTP serviceLogin")

    if slObj.number(forKey: "code", fallback: -1) == 0,
       slObj.isTruthy(forKey: "location"),
       slObj.isTruthy(forKey: "ssecurity") {
        let creds = try await exchangeAuthObject(
            transport,
            session.jar,
            slRes,
            slObj,
            session.deviceId,
            "",
            slRaw
        )
        store.delete(challengeId)
        return creds
    }

    // 尝试 3：用 slObj 的新三元组重新走 /pass/serviceLoginAuth2。
    let freshMeta = AuthMeta(
        sign: slObj.value(forKey: "_sign")?.jsString() ?? "",
        qs: slObj.value(forKey: "qs")?.jsString()
            ?? "?sid=\(AuthConstants.defaultSid)&_json=true",
        callback: slObj.value(forKey: "callback")?.jsString() ?? AuthConstants.defaultStsCallback
    )
    var authForm = MiFormParams([
        ("sid", AuthConstants.defaultSid),
        ("hash", session.passwordHash),
        ("callback", freshMeta.callback),
        ("qs", freshMeta.qs),
        ("user", session.email),
        ("_json", "true"),
        ("_locale", "en"),
    ])
    if !freshMeta.sign.isEmpty { authForm.set("_sign", freshMeta.sign) }

    let authRes = try await fetchWithJar(
        transport,
        session.jar,
        "\(AuthConstants.accountDomain)/pass/serviceLoginAuth2",
        method: "POST",
        headers: ["Content-Type": "application/x-www-form-urlencoded"],
        body: authForm.toString()
    )
    let authRaw = AuthConstants.stripXiaomiJsonPrefix(authRes.text)
    let authObj = try AuthConstants.parsePassportJson(authRes, "post-OTP serviceLoginAuth2")
    let authCode = authObj.number(forKey: "code", fallback: -1)

    if authCode == 0, authObj.isTruthy(forKey: "location"), authObj.isTruthy(forKey: "ssecurity") {
        let creds = try await exchangeAuthObject(
            transport,
            session.jar,
            authRes,
            authObj,
            session.deviceId,
            "",
            authRaw
        )
        store.delete(challengeId)
        return creds
    }

    // 尝试 4：已有有效 passToken 时直接刷新会话。
    let passToken = session.jar.find("passToken")
    let userId = firstNonEmpty(inlineUserId, session.jar.find("userId") ?? "", session.userId ?? "")
    if let passToken, !passToken.isEmpty, !userId.isEmpty {
        let creds = try await refreshSession(
            MiCredentials(
                userId: userId,
                ssecurity: "",
                serviceToken: "",
                passToken: passToken,
                deviceId: session.deviceId,
                region: ""
            ),
            transport
        )
        store.delete(challengeId)
        return creds
    }

    store.delete(challengeId)
    if isSecuritySetupInterstitialUrl(finishUrl)
        || (finishSts.map { isSecuritySetupInterstitialUrl($0.finalUrl) } ?? false) {
        throw AuthError.message(
            "Xiaomi requires completing account security setup (such as binding a recovery email) before signing in. Please sign in once at account.xiaomi.com, finish the prompt, and then sign in here again."
        )
    }
    let authDesc = authObj.value(forKey: "desc")?.jsString()
        ?? authObj.value(forKey: "description")?.jsString()
        ?? ""
    throw AuthError.message(
        "OTP verified, but final login returned code \(JsNumber.toString(authCode)) (\(authDesc)). Please try signing in again."
    )
}

/// `verifyEmailOtp` 的别名，支持邮箱与手机短信两种通道。
public func verifyOtp(
    _ challengeId: String,
    _ otpCode: String,
    _ transportOverride: (any MiHttpTransport)? = nil,
    _ options: AuthSessionScopeOptions = AuthSessionScopeOptions()
) async throws -> MiCredentials {
    try await verifyEmailOtp(challengeId, otpCode, transportOverride, options)
}

private func firstNonEmpty(_ values: String...) -> String {
    for value in values where !value.isEmpty { return value }
    return ""
}
