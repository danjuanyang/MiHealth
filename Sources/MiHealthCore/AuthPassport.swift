import Foundation

/// 与原项目 `miclient/auth/passport.ts` 对应：邮箱/手机号 + 密码直接登录小米 Passport，
/// 并处理图形验证码与邮箱/短信二次验证两类挑战。

private func trimmedText(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// 取错误的 `message`（对应原版 `(err as Error).message`）。
func authErrorMessage(_ error: Error) -> String {
    if let authError = error as? AuthError { return authError.message }
    if let expired = error as? MiAuthExpiredError { return expired.message }
    return (error as NSError).localizedDescription
}

public struct PasswordCaptchaAnswer: Sendable {
    public var challengeId: String
    public var code: String

    public init(challengeId: String, code: String) {
        self.challengeId = challengeId
        self.code = code
    }
}

public func loginWithPassword(
    _ email: String,
    _ password: String,
    _ existingDeviceId: String? = nil,
    _ captcha: PasswordCaptchaAnswer? = nil,
    _ transport: (any MiHttpTransport)? = nil,
    _ options: AuthSessionScopeOptions = AuthSessionScopeOptions()
) async throws -> PasswordLoginOutcome {
    let store: any AuthChallengeStore = options.store ?? defaultAuthChallengeStore
    store.prune(nowMs: AuthHooks.nowMs())

    var jar: SimpleCookieJar
    var deviceId: String
    var meta: AuthMeta
    var effectiveEmail = trimmedText(email)
    var effectivePasswordHash = XiaomiCrypto.md5HexUpper(password)
    var activeTransport: any MiHttpTransport = transport ?? URLSessionMiHttpTransport()
    var effectiveOwnerId = options.ownerId

    if let captcha {
        guard let prev = store.get(captcha.challengeId), prev.ownerId == options.ownerId else {
            throw AuthError.message("Captcha session expired. Please try signing in again.")
        }
        jar = prev.jar
        deviceId = prev.deviceId
        meta = prev.meta
        effectiveEmail = prev.email
        effectivePasswordHash = prev.passwordHash
        effectiveOwnerId = effectiveOwnerId ?? prev.ownerId
        activeTransport = transport ?? prev.transport
        if let captchaIck = prev.captchaIck, !captchaIck.isEmpty {
            jar.setOverride("ick", captchaIck, ".xiaomi.com")
        }
    } else {
        jar = SimpleCookieJar()
        let providedDeviceId = trimmedText(existingDeviceId ?? "")
        deviceId = providedDeviceId.isEmpty ? AuthHooks.generateDeviceId() : providedDeviceId
        meta = try await fetchMetaLoginData(activeTransport, jar, deviceId)
    }

    var form = MiFormParams([
        ("sid", AuthConstants.defaultSid),
        ("hash", effectivePasswordHash),
        ("callback", meta.callback),
        ("qs", meta.qs),
        ("user", effectiveEmail),
        ("_json", "true"),
        ("_locale", "en"),
    ])
    if !meta.sign.isEmpty { form.set("_sign", meta.sign) }
    if let captcha, !trimmedText(captcha.code).isEmpty {
        form.set("captCode", trimmedText(captcha.code))
    }

    let res = try await fetchWithJar(
        activeTransport,
        jar,
        "\(AuthConstants.accountDomain)/pass/serviceLoginAuth2",
        method: "POST",
        headers: ["Content-Type": "application/x-www-form-urlencoded"],
        body: form.toString()
    )
    if let captcha {
        store.delete(captcha.challengeId)
    }
    let rawAuthText = AuthConstants.stripXiaomiJsonPrefix(res.text)
    let obj = try AuthConstants.parsePassportJson(res, "serviceLoginAuth2")
    let code = obj.number(forKey: "code", fallback: -1)

    if code == 0, obj.isTruthy(forKey: "location"), obj.isTruthy(forKey: "ssecurity") {
        let credentials = try await exchangeAuthObject(
            activeTransport,
            jar,
            res,
            obj,
            deviceId,
            "",
            rawAuthText
        )
        return .success(credentials)
    }

    // 需要图形验证码（87001）
    if obj.isTruthy(forKey: "captchaUrl") {
        let capUrl = AuthConstants.absAccountUrl(obj.value(forKey: "captchaUrl")?.jsString() ?? "")
        guard isAllowedXiaomiHost(capUrl) else {
            throw AuthError.message("Blocked unexpected captcha URL host.")
        }
        let imgRes = try await fetchWithJar(activeTransport, jar, capUrl, method: "GET", responseType: "bytes")
        let imgBytes = imgRes.bytes ?? []
        let captchaIck = authGetHeader(imgRes, "ick") ?? jar.find("ick")
        let challengeId = AuthHooks.generateDeviceId()
        let pending = PendingSession(
            jar: jar,
            transport: activeTransport,
            email: effectiveEmail,
            passwordHash: effectivePasswordHash,
            deviceId: deviceId,
            meta: meta,
            ownerId: effectiveOwnerId,
            createdAt: AuthHooks.nowMs()
        )
        pending.captchaIck = captchaIck
        store.set(challengeId, pending)
        return .challenge(
            PendingLoginChallenge(
                type: .captcha,
                message: "Xiaomi requires a captcha verification.",
                challengeId: challengeId,
                captchaImageBase64: "data:image/jpeg;base64,\(XiaomiCrypto.base64(imgBytes))"
            )
        )
    }

    // 需要二次验证（邮箱或手机短信）
    if obj.isTruthy(forKey: "notificationUrl") {
        let challengeId = AuthHooks.generateDeviceId()
        let pending = PendingSession(
            jar: jar,
            transport: activeTransport,
            email: effectiveEmail,
            passwordHash: effectivePasswordHash,
            deviceId: deviceId,
            meta: meta,
            ownerId: effectiveOwnerId,
            createdAt: AuthHooks.nowMs()
        )
        if obj.isTruthy(forKey: "userId") {
            pending.userId = obj.value(forKey: "userId")?.jsString()
        }
        pending.notificationUrl = AuthConstants.absAccountUrl(
            obj.value(forKey: "notificationUrl")?.jsString() ?? ""
        )
        store.set(challengeId, pending)

        var channel: OtpChannel = .email
        var availableChannels: [OtpChannel] = [.email]
        var maskedTarget = ""
        var otpSentNote = ""
        var captchaImageBase64: String?
        var otpSendNeedsCaptcha = false
        do {
            let sent = try await sendEmailOtp(
                challengeId,
                activeTransport,
                SendOtpOptions(
                    allowChannelFallback: true,
                    ownerId: effectiveOwnerId,
                    store: store
                )
            )
            channel = sent.channel
            availableChannels = sent.availableChannels
            maskedTarget = sent.maskedTarget
            captchaImageBase64 = sent.captchaImageBase64
            otpSendNeedsCaptcha = sent.otpSendNeedsCaptcha ?? false
            otpSentNote = sent.message ?? (otpSendNeedsCaptcha
                ? formatOtpCaptchaMessage(channel, maskedTarget)
                : formatOtpSentMessage(channel, maskedTarget))
        } catch {
            if let flags = pending.availableFlags, !flags.isEmpty {
                availableChannels = flags.map(flagToChannel)
                channel = flagToChannel(pending.activeFlag ?? flags[0])
            }
            otpSentNote = "Could not auto-send verification code (\(authErrorMessage(error))). "
                + "Please click Resend or try another verification method."
        }

        return .challenge(
            PendingLoginChallenge(
                type: .otp,
                message: otpSentNote,
                challengeId: challengeId,
                channel: channel,
                availableChannels: availableChannels,
                maskedTarget: maskedTarget,
                notificationUrl: pending.notificationUrl,
                captchaImageBase64: captchaImageBase64,
                otpSendNeedsCaptcha: otpSendNeedsCaptcha ? true : nil
            )
        )
    }

    let desc = obj.value(forKey: "desc")?.jsString()
        ?? obj.value(forKey: "description")?.jsString()
        ?? "Xiaomi login failed (code \(JsNumber.toString(code)))"
    throw AuthError.message(desc)
}
