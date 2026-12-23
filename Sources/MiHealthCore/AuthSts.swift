import Foundation

/// 与原项目 `miclient/auth/sts.ts` 对应。

public struct StsRedirectResult: Sendable, Equatable {
    public var serviceToken: String
    public var ssecurity: String
    public var region: String
    public var cUserId: String
    public var userId: String
    public var passToken: String
    public var finalUrl: String
}

private nonisolated(unsafe) let usRegionRegex: NSRegularExpression? = {
    try? NSRegularExpression(pattern: "\\bus\\b|united\\s*states|america|oregon")
}()

private nonisolated(unsafe) let regionHostRegex: NSRegularExpression? = {
    try? NSRegularExpression(pattern: "\\A([a-z0-9]+)\\.hlth\\.io\\.mi\\.com\\z")
}()

private nonisolated(unsafe) let inlineStsUrlRegex: NSRegularExpression? = {
    try? NSRegularExpression(
        pattern: "https://[a-z0-9.-]*(?:hlth\\.io\\.mi\\.com|sts[^\\s\"'<>]*)[^\\s\"'<>]*",
        options: [.caseInsensitive]
    )
}()

/// 从 STS 地址识别实际数据分片：优先看机房（`p_idc`），其次注册地（`p_ur`），最后看主机名。
public func extractRegionFromUrl(_ url: String) -> String? {
    guard let parsed = MiURL.parse(url) else { return nil }

    if let pIdc = parsed.queryValue("p_idc"), !pIdc.isEmpty {
        let lower = pIdc.lowercased()
        if lower.contains("china") { return "cn" }
        if lower.contains("singapore") { return "sg" }
        if lower.contains("germany") || lower.contains("europe") { return "de" }
        if lower.contains("russia") { return "ru" }
        if lower.contains("india") { return "i2" }
        let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
        if usRegionRegex?.firstMatch(in: lower, options: [], range: range) != nil { return "us" }
    }
    if let pUr = parsed.queryValue("p_ur"), !pUr.isEmpty { return pUr }

    let host = parsed.hostname
    if host == "hlth.io.mi.com" { return "cn" }
    let range = NSRange(host.startIndex..<host.endIndex, in: host)
    if let match = regionHostRegex?.firstMatch(in: host, options: [], range: range), match.numberOfRanges > 1,
       let sub = Range(match.range(at: 1), in: host) {
        let candidate = String(host[sub])
        if allMiRegions.contains(candidate) { return candidate }
    }
    return nil
}

/// 只允许 https 的小米/米家域，防止登录链路被重定向到第三方主机。
public func isAllowedXiaomiHost(_ url: String) -> Bool {
    guard let parsed = MiURL.parse(url), parsed.scheme == "https" else { return false }
    let host = parsed.hostname
    return host == "xiaomi.com" || host.hasSuffix(".xiaomi.com")
        || host == "mi.com" || host.hasSuffix(".mi.com")
}

/// 从 `extension-pragma` 响应头里取 `ssecurity`。
public func parseExtensionPragmaSsecurity(_ res: MiHttpResponse) -> String {
    guard let raw = authGetHeader(res, "extension-pragma"), !raw.isEmpty else { return "" }
    guard let parsed = MiJSON.parse(raw), case .object = parsed else { return "" }
    guard let value = parsed["ssecurity"], case .string(let ssecurity) = value else { return "" }
    let trimmed = ssecurity.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "" : trimmed
}

private func resolveAgainst(_ location: String, _ currentUrl: String) throws -> String {
    guard let base = MiURL.parse(currentUrl) else {
        throw AuthError.message("Invalid URL: \(currentUrl)")
    }
    guard let next = MiURL.resolve(location, base: base) else {
        throw AuthError.message("Invalid redirect target: \(location)")
    }
    return next.absoluteString()
}

/// 手动跟随重定向链，最多 `maxHops` 跳；遇到非小米主机即停止。
public func fetchFollowingRedirects(
    _ transport: any MiHttpTransport,
    _ jar: SimpleCookieJar,
    _ startUrl: String,
    _ maxHops: Int = 6
) async throws -> (res: MiHttpResponse, finalUrl: String) {
    guard isAllowedXiaomiHost(startUrl) else {
        throw AuthError.message("Blocked unexpected Xiaomi auth URL host.")
    }
    var currentUrl = startUrl
    var res = try await fetchWithJar(transport, jar, currentUrl, method: "GET")
    for _ in 0..<maxHops {
        guard res.status >= 300, res.status < 400,
              let location = authGetHeader(res, "location"), !location.isEmpty else {
            break
        }
        let nextUrl = try resolveAgainst(location, currentUrl)
        if !isAllowedXiaomiHost(nextUrl) { break }
        currentUrl = nextUrl
        res = try await fetchWithJar(transport, jar, currentUrl, method: "GET")
    }
    return (res, currentUrl)
}

/// 跟随 STS 重定向链，收集 serviceToken / ssecurity / 区域与身份 Cookie。
///
/// - Parameter stopOnServiceToken: 拿到 serviceToken 就停；OTP 收尾阶段传 `false`，
///   以便继续跟进 `Auth2/end` 的 `extension-pragma` 与内联 STS 地址。
public func followStsRedirects(
    _ transport: any MiHttpTransport,
    _ jar: SimpleCookieJar,
    _ startUrl: String,
    _ maxHops: Int = 12,
    _ stopOnServiceToken: Bool = true
) async throws -> StsRedirectResult {
    guard isAllowedXiaomiHost(startUrl) else {
        throw AuthError.message("Blocked unexpected STS URL host.")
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
        let res = try await fetchWithJar(transport, jar, currentUrl, method: "GET")
        if let detected = extractRegionFromUrl(currentUrl), !detected.isEmpty, region.isEmpty {
            region = detected
        }

        let pragmaSsec = parseExtensionPragmaSsecurity(res)
        if !pragmaSsec.isEmpty { ssecurity = pragmaSsec }

        let namedHeader = authGetHeader(res, "\(AuthConstants.defaultSid)_serviceToken") ?? ""
        let headerServiceToken = namedHeader.isEmpty
            ? (authGetHeader(res, "serviceToken") ?? "")
            : namedHeader
        if !headerServiceToken.isEmpty, AuthConstants.isValidTokenValue(headerServiceToken) {
            serviceToken = headerServiceToken.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let jarToken = jar.findServiceToken(AuthConstants.defaultSid) {
            serviceToken = jarToken
        }

        let nextCUserId = extractHeaderOrCookie(res, jar, "cUserId")
        if !nextCUserId.isEmpty { cUserId = nextCUserId }
        let nextUserId = extractHeaderOrCookie(res, jar, "userId")
        if !nextUserId.isEmpty { userId = nextUserId }
        let nextPassToken = extractHeaderOrCookie(res, jar, "passToken")
        if !nextPassToken.isEmpty { passToken = nextPassToken }

        if res.status >= 300, res.status < 400,
           let location = authGetHeader(res, "location"), !location.isEmpty {
            let nextUrl = try resolveAgainst(location, currentUrl)
            guard isAllowedXiaomiHost(nextUrl) else {
                let host = MiURL.parse(nextUrl)?.hostname ?? nextUrl
                throw AuthError.message("Blocked unexpected STS redirect host: \(host)")
            }
            if let locRegion = extractRegionFromUrl(nextUrl), !locRegion.isEmpty {
                region = locRegion
            }
            if stopOnServiceToken, !serviceToken.isEmpty { break }
            currentUrl = nextUrl
            continue
        }

        // 小米 Auth2/end 偶尔第一次返回 HTTP 200 的「Xiaomi Account - Tips」页面，
        // 紧接着第二次 GET 才给出 302 + extension-pragma。
        if !stopOnServiceToken, !tipsRetried, res.status == 200,
           res.text.contains("Xiaomi Account - Tips") {
            tipsRetried = true
            continue
        }

        // Auth2/end 在 extension-pragma 里给了 ssecurity、正文里内联了 STS 地址时，跟进该地址。
        if !stopOnServiceToken, !ssecurity.isEmpty, serviceToken.isEmpty, !res.text.isEmpty {
            let range = NSRange(res.text.startIndex..<res.text.endIndex, in: res.text)
            if let match = inlineStsUrlRegex?.firstMatch(in: res.text, options: [], range: range),
               let sub = Range(match.range, in: res.text) {
                let candidate = String(res.text[sub])
                if isAllowedXiaomiHost(candidate), candidate != currentUrl {
                    currentUrl = candidate
                    continue
                }
            }
        }

        break
    }

    return StsRedirectResult(
        serviceToken: serviceToken,
        ssecurity: ssecurity,
        region: region,
        cUserId: cUserId,
        userId: userId,
        passToken: passToken,
        finalUrl: currentUrl
    )
}

/// 取 `serviceLogin` 的签名三元组（`_sign` / `qs` / `callback`）。
public func fetchMetaLoginData(
    _ transport: any MiHttpTransport,
    _ jar: SimpleCookieJar,
    _ deviceId: String
) async throws -> AuthMeta {
    jar.set("deviceId", deviceId, ".xiaomi.com")
    let url = "\(AuthConstants.accountDomain)/pass/serviceLogin"
        + "?sid=\(JsEncoding.encodeURIComponent(AuthConstants.defaultSid))&_json=true"
    let res = try await fetchWithJar(transport, jar, url, method: "GET")
    let obj = try AuthConstants.parsePassportJson(res, "serviceLogin")
    return AuthMeta(
        sign: obj.value(forKey: "_sign")?.jsString() ?? "",
        qs: obj.value(forKey: "qs")?.jsString()
            ?? "?sid=\(AuthConstants.defaultSid)&_json=true",
        callback: obj.value(forKey: "callback")?.jsString() ?? AuthConstants.defaultStsCallback
    )
}

private func trimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// 把 Passport 的授权对象换成可用的 `MiCredentials`。
///
/// - Parameter throwAuthExpired: 会话刷新路径上把失败统一抛成 `MiAuthExpiredError`。
public func exchangeAuthObject(
    _ transport: any MiHttpTransport,
    _ jar: SimpleCookieJar,
    _ res: MiHttpResponse,
    _ obj: MiJSON,
    _ deviceId: String,
    _ oldPassToken: String = "",
    _ rawText: String = "",
    _ throwAuthExpired: Bool = false
) async throws -> MiCredentials {
    let rawObjUserId = obj.value(forKey: "userId").map { trimmed($0.jsString()) } ?? ""
    let userId = rawObjUserId.isEmpty ? trimmed(extractHeaderOrCookie(res, jar, "userId")) : rawObjUserId
    let ssecurity = obj.value(forKey: "ssecurity")?.jsString() ?? ""
    let rawNonce = AuthConstants.extractRawNonce(rawText)
    let nonce = rawNonce.isEmpty ? (obj.value(forKey: "nonce")?.jsString() ?? "") : rawNonce
    let location = obj.value(forKey: "location")?.jsString() ?? ""
    let rawHeaderPass = trimmed(authGetHeader(res, "passToken") ?? "")
    let headerPass = AuthConstants.isValidTokenValue(rawHeaderPass) ? rawHeaderPass : ""
    let rawBodyPass = trimmed(obj.value(forKey: "passToken")?.jsString() ?? "")
    let bodyPassToken = AuthConstants.isValidTokenValue(rawBodyPass) ? rawBodyPass : ""
    let cookiePassToken = jar.find("passToken") ?? ""
    var passToken = headerPass.isEmpty
        ? (bodyPassToken.isEmpty ? (cookiePassToken.isEmpty ? oldPassToken : cookiePassToken) : bodyPassToken)
        : headerPass

    if let rePassTokenHeader = authGetHeader(res, "re-pass-token"), !rePassTokenHeader.isEmpty,
       !oldPassToken.isEmpty, !bodyPassToken.isEmpty, bodyPassToken != oldPassToken {
        if trimmed(rePassTokenHeader).uppercased() != XiaomiCrypto.md5HexUpper(oldPassToken) {
            passToken = oldPassToken
        }
    }

    guard !location.isEmpty, !ssecurity.isEmpty else {
        let msg = "Xiaomi login did not return STS location/ssecurity."
        if throwAuthExpired { throw MiAuthExpiredError.expired(msg) }
        throw AuthError.message(msg)
    }

    var stsUrl = AuthConstants.absAccountUrl(location)
    if !nonce.isEmpty, !stsUrl.contains("clientSign=") {
        let sign = JsEncoding.encodeURIComponent(
            XiaomiCrypto.computeClientSign(nonce: nonce, ssecurity: ssecurity)
        )
        let sep = stsUrl.contains("?") ? "&" : "?"
        stsUrl = "\(stsUrl)\(sep)clientSign=\(sign)&_userIdNeedEncrypt=true"
    }

    // STS 交换使用全新的 Cookie 罐，避免 account.xiaomi.com 的 Cookie 被误当成 miothealth serviceToken。
    let stsJar = SimpleCookieJar()
    stsJar.set("deviceId", deviceId, ".xiaomi.com")
    let sts = try await followStsRedirects(transport, stsJar, stsUrl)
    guard !sts.serviceToken.isEmpty else {
        let msg = "Failed to obtain serviceToken from Xiaomi STS redirect."
        if throwAuthExpired { throw MiAuthExpiredError.expired(msg) }
        throw AuthError.message(msg)
    }

    var cUserId = ""
    if let value = obj.value(forKey: "cUserId"), case .string(let s) = value, !trimmed(s).isEmpty {
        cUserId = trimmed(s)
    } else if let value = obj.value(forKey: "encryptedUserId"), case .string(let s) = value,
              !trimmed(s).isEmpty {
        cUserId = trimmed(s)
    } else if !sts.cUserId.isEmpty {
        cUserId = sts.cUserId
    }

    let resolvedUserId = userId.isEmpty ? trimmed(sts.userId) : userId
    guard !resolvedUserId.isEmpty else {
        let msg = "Xiaomi login did not return a valid userId."
        if throwAuthExpired { throw MiAuthExpiredError.expired(msg) }
        throw AuthError.message(msg)
    }

    return MiCredentials(
        userId: resolvedUserId,
        ssecurity: ssecurity,
        serviceToken: sts.serviceToken,
        passToken: passToken.isEmpty ? sts.passToken : passToken,
        deviceId: deviceId,
        region: normalizeMiRegion(sts.region),
        cUserId: cUserId
    )
}

/// 用长期有效的 `passToken` 刷新短期的 `serviceToken` + `ssecurity`。
public func refreshSession(
    _ current: MiCredentials,
    _ transport: any MiHttpTransport = URLSessionMiHttpTransport()
) async throws -> MiCredentials {
    guard !current.passToken.isEmpty, !current.userId.isEmpty else {
        throw MiAuthExpiredError.expired("Cannot refresh Mi session without passToken and userId.")
    }

    let trimmedDeviceId = trimmed(current.deviceId)
    let deviceId = trimmedDeviceId.isEmpty ? AuthHooks.generateDeviceId() : trimmedDeviceId
    let jar = SimpleCookieJar()
    jar.set("deviceId", deviceId, ".xiaomi.com")
    jar.set("userId", current.userId, ".xiaomi.com")
    jar.set("passToken", current.passToken, ".xiaomi.com")

    let params = MiFormParams([
        ("sid", AuthConstants.defaultSid),
        ("_json", "true"),
        ("callback", AuthConstants.defaultStsCallback),
        ("d", deviceId),
    ])
    let res = try await fetchWithJar(
        transport,
        jar,
        "\(AuthConstants.accountDomain)/pass/serviceLogin?\(params.toString())",
        method: "GET"
    )
    let rawText = AuthConstants.stripXiaomiJsonPrefix(res.text)
    let obj = try AuthConstants.parsePassportJson(res, "refreshSession serviceLogin")
    let code = obj.number(forKey: "code", fallback: -1)

    guard code == 0, obj.isTruthy(forKey: "location"), obj.isTruthy(forKey: "ssecurity") else {
        throw MiAuthExpiredError.expired(
            "Mi session refresh rejected (code \(JsNumber.toString(code))). Please sign in again."
        )
    }

    var refreshed = try await exchangeAuthObject(
        transport,
        jar,
        res,
        obj,
        deviceId,
        current.passToken,
        rawText,
        true
    )
    if !current.region.isEmpty { refreshed.region = current.region }
    if (refreshed.cUserId ?? "").isEmpty { refreshed.cUserId = current.cUserId }
    return refreshed
}
