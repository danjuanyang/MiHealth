import Foundation

/// 内存 CookieJar，语义与参考 `auth/cookieJar.ts` 的 `SimpleCookieJar` 一致。
final class SimpleCookieJar {
    private struct Entry {
        var name: String
        var value: String
        var domain: String
        var hostOnly: Bool
        var seq: Int
    }

    private var cookies: [String: Entry] = [:]
    private var nextSeq = 1

    /// 单值小米 Passport 认证/身份 Cookie：`.xiaomi.com` 或 `account.xiaomi.com` 上
    /// 新下发的值必须覆盖兄弟 Xiaomi 域上的旧值，而不能被旧的 host-only 条目遮蔽。
    private static let singleValuedAuthCookies: Set<String> = [
        "identity_session", "ick", "step1Token", "passToken", "userId", "cUserId",
    ]

    private static func cookieKey(_ domain: String, _ hostOnly: Bool, _ name: String) -> String {
        "\(domain)|\(hostOnly ? "H" : "D")|\(name)"
    }

    func set(name: String, value: String, domain: String = ".xiaomi.com", hostOnly: Bool = false) {
        let clean = Self.unquote(value)
        let normDomain = normalizeCookieDomain(domain)
        if clean.isEmpty || clean.uppercased() == "EXPIRED" {
            delete(name: name, domain: normDomain, hostOnly: hostOnly)
            return
        }
        cookies[Self.cookieKey(normDomain, hostOnly, name)] = Entry(
            name: name, value: clean, domain: normDomain, hostOnly: hostOnly, seq: nextSeq
        )
        nextSeq += 1
    }

    /// 设置域 Cookie，并删除该域及子域下同名旧条目（含 host-only）。
    func setOverride(name: String, value: String, domain: String = ".xiaomi.com") {
        let normDomain = normalizeCookieDomain(domain)
        for (key, entry) in Array(cookies) where entry.name == name &&
            (entry.domain == normDomain || entry.domain.hasSuffix(".\(normDomain)")) {
            cookies.removeValue(forKey: key)
        }
        set(name: name, value: value, domain: domain, hostOnly: false)
    }

    func delete(name: String, domain: String? = nil, hostOnly: Bool? = nil) {
        if let domain = domain {
            let target = normalizeCookieDomain(domain)
            if let hostOnly = hostOnly {
                cookies.removeValue(forKey: Self.cookieKey(target, hostOnly, name))
            } else {
                cookies.removeValue(forKey: Self.cookieKey(target, true, name))
                cookies.removeValue(forKey: Self.cookieKey(target, false, name))
            }
            return
        }
        for (key, entry) in Array(cookies) where entry.name == name {
            cookies.removeValue(forKey: key)
        }
    }

    /// 吸收响应中的 `setCookies`（解析 name/value/domain/path/secure/expires）。
    func absorb(response: MiHttpResponse, requestHost: String = "account.xiaomi.com") {
        ingestSetCookies(response.setCookies, requestHost: requestHost)
    }

    func ingestSetCookies(_ setCookies: [String], requestHost: String) {
        let reqHost = normalizeCookieDomain(requestHost)
        for raw in setCookies {
            let parts = raw.split(separator: ";", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let first = parts.first, !first.isEmpty,
                  let eq = first.firstIndex(of: "="), eq != first.startIndex else { continue }
            let name = String(first[first.startIndex..<eq]).trimmingCharacters(in: .whitespaces)
            let rawValue = String(first[first.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            let cleanValue = Self.unquote(rawValue)

            var domain = reqHost
            var hostOnly = true
            var domainRejected = false
            var expired = cleanValue.isEmpty || cleanValue.uppercased() == "EXPIRED"

            func isTrustedXiaomiDomain(_ d: String) -> Bool {
                d == "xiaomi.com" || d.hasSuffix(".xiaomi.com") || d == "mi.com" || d.hasSuffix(".mi.com")
            }

            for attr in parts.dropFirst() {
                let lower = attr.lowercased()
                if lower.hasPrefix("domain=") {
                    let specified = normalizeCookieDomain(String(attr.dropFirst(7)))
                    if !specified.isEmpty {
                        let directMatch = reqHost == specified || reqHost.hasSuffix(".\(specified)")
                        // Xiaomi STS（`sts-hlth.io.mi.com`）会下发 `Domain=.hlth.io.mi.com` 的
                        // `miothealth_serviceToken`；仅当请求 host 与 Domain 均为 Xiaomi/Mi 域时允许兄弟域，
                        // 否则按 RFC 6265 §5.3 拒绝域外注入。
                        let xiaomiSiblingMatch = isTrustedXiaomiDomain(reqHost) && isTrustedXiaomiDomain(specified)
                        if directMatch || xiaomiSiblingMatch {
                            domain = specified
                            hostOnly = false
                        } else {
                            domainRejected = true
                        }
                    }
                } else if lower.hasPrefix("max-age=") {
                    let rawAge = String(attr.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                    if let maxAge = Int(rawAge), maxAge <= 0 {
                        expired = true
                    }
                } else if lower.hasPrefix("expires=") {
                    let rawDate = String(attr.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                    if let exp = Self.parseHttpDate(rawDate), exp.timeIntervalSinceNow <= 0 {
                        expired = true
                    }
                }
            }
            if domainRejected { continue }

            let isSingleValued = Self.singleValuedAuthCookies.contains(name) &&
                (domain == "xiaomi.com" || domain.hasSuffix(".xiaomi.com"))

            if expired {
                if isSingleValued && !hostOnly {
                    // 域级过期（`Domain=.xiaomi.com; Max-Age=0`）清扫该域下所有 host-only/子域条目；
                    // 子域上的 host-only EXPIRED 不得清掉父域 `.xiaomi.com` Cookie。
                    for (key, entry) in Array(cookies) where entry.name == name &&
                        (entry.domain == domain || entry.domain.hasSuffix(".\(domain)")) {
                        cookies.removeValue(forKey: key)
                    }
                } else {
                    delete(name: name, domain: domain, hostOnly: hostOnly)
                }
            } else {
                if isSingleValued {
                    for (key, entry) in Array(cookies) where entry.name == name &&
                        (entry.domain == "xiaomi.com" || entry.domain.hasSuffix(".xiaomi.com")) {
                        cookies.removeValue(forKey: key)
                    }
                }
                cookies[Self.cookieKey(domain, hostOnly, name)] = Entry(
                    name: name, value: cleanValue, domain: domain, hostOnly: hostOnly, seq: nextSeq
                )
                nextSeq += 1
            }
        }
    }

    /// 按 RFC 6265 生成指定 host 的 Cookie 头（更具体的域、host-only、较新条目优先）。
    func headerForHost(_ host: String) -> String {
        let h = normalizeCookieDomain(host)
        struct Candidate {
            var name: String
            var value: String
            var domainLen: Int
            var hostOnly: Bool
            var seq: Int
        }
        var candidates: [Candidate] = []
        for entry in cookies.values {
            let matches = entry.hostOnly
                ? h == entry.domain
                : h == entry.domain || h.hasSuffix(".\(entry.domain)")
            if matches {
                candidates.append(Candidate(
                    name: entry.name, value: entry.value, domainLen: entry.domain.count,
                    hostOnly: entry.hostOnly, seq: entry.seq
                ))
            }
        }
        candidates.sort { a, b in
            if a.domainLen != b.domainLen { return a.domainLen < b.domainLen }
            if a.hostOnly != b.hostOnly { return !a.hostOnly && b.hostOnly }
            return a.seq < b.seq
        }
        var order: [String] = []
        var matched: [String: String] = [:]
        for c in candidates {
            if matched[c.name] == nil { order.append(c.name) }
            matched[c.name] = c.value
        }
        return order.compactMap { name in
            guard let v = matched[name] else { return nil }
            return "\(name)=\(v)"
        }.joined(separator: "; ")
    }

    func cookieHeader(for url: String) -> String {
        guard let host = URL(string: url)?.host else { return "" }
        return headerForHost(host)
    }

    func find(_ name: String, domainFilter: ((String) -> Bool)? = nil) -> String? {
        var best: Entry?
        for entry in cookies.values where entry.name == name && isValidTokenValue(entry.value) {
            if let domainFilter = domainFilter, !domainFilter(entry.domain) { continue }
            if best == nil || entry.seq > best!.seq { best = entry }
        }
        return best?.value
    }

    func findServiceToken(_ sid: String = DEFAULT_SID) -> String? {
        if let v = find("\(sid)_serviceToken") { return v }
        return find("serviceToken") { d in d == "mi.com" || d.hasSuffix(".mi.com") }
    }

    private static func unquote(_ value: String) -> String {
        var v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") {
            v = String(v.dropFirst().dropLast())
        }
        return v.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 解析 HTTP 日期（RFC 1123 / RFC 850 / asctime），失败返回 nil。
    private static let httpDateFormatters: [DateFormatter] = {
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy",
        ]
        return formats.map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(identifier: "GMT")
            df.dateFormat = fmt
            return df
        }
    }()

    private static func parseHttpDate(_ raw: String) -> Date? {
        for df in httpDateFormatters {
            if let d = df.date(from: raw) { return d }
        }
        return nil
    }
}

/// 带 CookieJar 的请求：自动附加 `User-Agent`（缺省 `DEFAULT_PASSPORT_UA`）与 Cookie 头，
/// 默认 `redirect: manual` 并吸收响应 `setCookies`。对应参考 `cookieJar.ts` 的 `fetchWithJar`。
func fetchWithJar(
    transport: MiHttpTransport,
    jar: SimpleCookieJar,
    url: String,
    method: String = "GET",
    headers: [String: String] = [:],
    body: String? = nil,
    redirect: MiHttpRequest.RedirectPolicy = .manual,
    responseType: MiHttpRequest.ResponseType = .text,
    timeoutMs: Int = 30_000
) async throws -> MiHttpResponse {
    var reqHeaders = headers
    let hasUA = reqHeaders.keys.contains { $0.lowercased() == "user-agent" }
    if !hasUA {
        reqHeaders["User-Agent"] = DEFAULT_PASSPORT_UA
    }
    if let host = URL(string: url)?.host {
        let cookieHeader = jar.headerForHost(host)
        if !cookieHeader.isEmpty {
            // 去掉调用方已有的 Cookie 键（不区分大小写）后统一设置。
            reqHeaders = reqHeaders.filter { $0.key.lowercased() != "cookie" }
            reqHeaders["Cookie"] = cookieHeader
        }
    }
    let req = MiHttpRequest(
        url: url,
        method: method,
        headers: reqHeaders,
        body: body,
        redirect: redirect,
        responseType: responseType,
        timeoutMs: timeoutMs
    )
    let res = try await transport.request(req)
    if let host = URL(string: url)?.host {
        jar.ingestSetCookies(res.setCookies, requestHost: host)
    }
    return res
}
