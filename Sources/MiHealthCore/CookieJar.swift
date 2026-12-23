import Foundation

/// 与原项目 `miclient/auth/cookieJar.ts` 对应。
///
/// 小米 Passport 的登录链路对 Cookie 语义非常敏感：同名 Cookie 可能同时存在于
/// `.xiaomi.com`、子域与 host-only 作用域上，谁生效取决于 RFC 6265 的「更具体域优先」，
/// 而 `identity_session` / `ick` / `passToken` 等单值认证 Cookie 又必须让新值覆盖旧值。
/// 这里逐条复刻原版的插入顺序、域匹配与覆盖规则。
public final class SimpleCookieJar: @unchecked Sendable {
    public struct Entry: Sendable, Equatable {
        public var name: String
        public var value: String
        public var domain: String
        public var hostOnly: Bool
        public var seq: Int
    }

    /// 单值认证 Cookie：在 `.xiaomi.com` 或其子域上签发的新值必须覆盖所有旧值。
    static let singleValuedAuthCookies: Set<String> = [
        "identity_session",
        "ick",
        "step1Token",
        "passToken",
        "userId",
        "cUserId",
    ]

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var nextSeq = 1

    public init() {}

    private static func cookieKey(domain: String, hostOnly: Bool, name: String) -> String {
        "\(domain)|\(hostOnly ? "H" : "D")|\(name)"
    }

    private func setEntry(_ key: String, _ entry: Entry) {
        if entries[key] == nil { order.append(key) }
        entries[key] = entry
    }

    private func removeKey(_ key: String) {
        guard entries.removeValue(forKey: key) != nil else { return }
        if let idx = order.firstIndex(of: key) { order.remove(at: idx) }
    }

    /// 去掉首尾成对的双引号，等价于 `value.replace(/^"(.*)"$/, '$1')`。
    private static func stripQuotes(_ value: String) -> String {
        guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return value }
        return String(value.dropFirst().dropLast())
    }

    private static func isTrustedXiaomiDomain(_ d: String) -> Bool {
        d == "xiaomi.com" || d.hasSuffix(".xiaomi.com") || d == "mi.com" || d.hasSuffix(".mi.com")
    }

    /// 调用方必须已持有锁。
    private func setLocked(_ name: String, _ value: String, _ domain: String, _ hostOnly: Bool) {
        let clean = Self.stripQuotes(value).trimmingCharacters(in: .whitespacesAndNewlines)
        let normDomain = AuthConstants.normalizeCookieDomain(domain)
        if clean.isEmpty || clean.uppercased() == "EXPIRED" {
            removeKey(Self.cookieKey(domain: normDomain, hostOnly: hostOnly, name: name))
            return
        }
        setEntry(
            Self.cookieKey(domain: normDomain, hostOnly: hostOnly, name: name),
            Entry(name: name, value: clean, domain: normDomain, hostOnly: hostOnly, seq: nextSeq)
        )
        nextSeq += 1
    }

    /// 调用方必须已持有锁。
    private func deleteLocked(_ name: String, _ domain: String?, _ hostOnly: Bool?) {
        if let domain {
            let target = AuthConstants.normalizeCookieDomain(domain)
            if let hostOnly {
                removeKey(Self.cookieKey(domain: target, hostOnly: hostOnly, name: name))
            } else {
                removeKey(Self.cookieKey(domain: target, hostOnly: true, name: name))
                removeKey(Self.cookieKey(domain: target, hostOnly: false, name: name))
            }
            return
        }
        for key in order.reversed() where entries[key]?.name == name {
            removeKey(key)
        }
    }

    public func set(_ name: String, _ value: String, _ domain: String = ".xiaomi.com", _ hostOnly: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        setLocked(name, value, domain, hostOnly)
    }

    /// 设置域级 Cookie，并清掉该域及其子域上所有同名旧值（否则旧的 host-only 值会遮蔽新值）。
    public func setOverride(_ name: String, _ value: String, _ domain: String = ".xiaomi.com") {
        lock.lock()
        defer { lock.unlock() }

        let normDomain = AuthConstants.normalizeCookieDomain(domain)
        for key in order.reversed() {
            guard let entry = entries[key], entry.name == name else { continue }
            if entry.domain == normDomain || entry.domain.hasSuffix(".\(normDomain)") {
                removeKey(key)
            }
        }
        setLocked(name, value, domain, false)
    }

    public func delete(_ name: String, _ domain: String? = nil, _ hostOnly: Bool? = nil) {
        lock.lock()
        defer { lock.unlock() }
        deleteLocked(name, domain, hostOnly)
    }

    /// 消化响应里的 `Set-Cookie` 头；`requestHost` 用于域归属与 RFC 6265 §5.3 校验。
    public func ingestSetCookies(_ setCookieHeaders: [String], _ requestHost: String) {
        lock.lock()
        defer { lock.unlock() }

        let reqHost = AuthConstants.normalizeCookieDomain(requestHost)
        for raw in splitSetCookieHeaderList(setCookieHeaders) {
            let parts = raw
                .split(separator: ";", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let first = parts.first else { continue }
            guard let eqIndex = first.firstIndex(of: "=") else { continue }
            let eqOffset = first.distance(from: first.startIndex, to: eqIndex)
            guard eqOffset > 0 else { continue }

            let name = String(first[first.startIndex..<eqIndex])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawValue = String(first[first.index(after: eqIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanValue = Self.stripQuotes(rawValue)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            var domain = reqHost
            var hostOnly = true
            var domainRejected = false
            var expired = cleanValue.isEmpty || cleanValue.uppercased() == "EXPIRED"

            for attr in parts.dropFirst() {
                let lower = attr.lowercased()
                if lower.hasPrefix("domain=") {
                    let specified = AuthConstants.normalizeCookieDomain(String(attr.dropFirst(7)))
                    if !specified.isEmpty {
                        let directMatch = reqHost == specified || reqHost.hasSuffix(".\(specified)")
                        // 小米 STS（sts-hlth.io.mi.com）会用 `Domain=.hlth.io.mi.com` 下发
                        // `miothealth_serviceToken`；仅当请求主机与 Domain 都是小米/米家域时才放行兄弟域，
                        // 其余跨域注入一律按 RFC 6265 §5.3 拒绝。
                        let siblingMatch = Self.isTrustedXiaomiDomain(reqHost)
                            && Self.isTrustedXiaomiDomain(specified)
                        if directMatch || siblingMatch {
                            domain = specified
                            hostOnly = false
                        } else {
                            domainRejected = true
                        }
                    }
                } else if lower.hasPrefix("max-age=") {
                    let maxAge = JsNumber.parse(String(attr.dropFirst(8)))
                    if !maxAge.isNaN && maxAge <= 0 { expired = true }
                } else if lower.hasPrefix("expires=") {
                    if let expMs = AuthDateParsing.parseMs(String(attr.dropFirst(8))),
                       expMs <= Double(AuthHooks.nowMs()) {
                        expired = true
                    }
                }
            }
            if domainRejected { continue }

            let isSingleValuedXiaomiAuth = Self.singleValuedAuthCookies.contains(name)
                && (domain == "xiaomi.com" || domain.hasSuffix(".xiaomi.com"))

            if expired {
                if isSingleValuedXiaomiAuth && !hostOnly {
                    // 域级过期（如 `Domain=.xiaomi.com; Max-Age=0`）清扫该域及子域上的同名项；
                    // 而子域上的 host-only `EXPIRED` 不能抹掉父域 `.xiaomi.com` 的 Cookie。
                    for key in order.reversed() {
                        guard let entry = entries[key], entry.name == name else { continue }
                        if entry.domain == domain || entry.domain.hasSuffix(".\(domain)") {
                            removeKey(key)
                        }
                    }
                } else {
                    deleteLocked(name, domain, hostOnly)
                }
            } else {
                if isSingleValuedXiaomiAuth {
                    for key in order.reversed() {
                        guard let entry = entries[key], entry.name == name else { continue }
                        if entry.domain == "xiaomi.com" || entry.domain.hasSuffix(".xiaomi.com") {
                            removeKey(key)
                        }
                    }
                }
                setEntry(
                    Self.cookieKey(domain: domain, hostOnly: hostOnly, name: name),
                    Entry(name: name, value: cleanValue, domain: domain, hostOnly: hostOnly, seq: nextSeq)
                )
                nextSeq += 1
            }
        }
    }

    /// 生成 `Cookie` 请求头：更具体的域（更长，其次 host-only）优先，同级取更新的值。
    public func headerForHost(_ host: String) -> String {
        lock.lock()
        defer { lock.unlock() }

        let h = AuthConstants.normalizeCookieDomain(host)
        var candidates: [Entry] = []
        for key in order {
            guard let entry = entries[key] else { continue }
            let matches = entry.hostOnly
                ? h == entry.domain
                : (h == entry.domain || h.hasSuffix(".\(entry.domain)"))
            if matches { candidates.append(entry) }
        }
        let sorted = candidates.stableSorted { a, b in
            if a.domain.count != b.domain.count { return a.domain.count < b.domain.count }
            let aHost = a.hostOnly ? 1 : 0
            let bHost = b.hostOnly ? 1 : 0
            if aHost != bHost { return aHost < bHost }
            return a.seq < b.seq
        }

        var matchedOrder: [String] = []
        var matched: [String: String] = [:]
        for c in sorted {
            if matched[c.name] == nil { matchedOrder.append(c.name) }
            matched[c.name] = c.value
        }
        return matchedOrder.map { "\($0)=\(matched[$0] ?? "")" }.joined(separator: "; ")
    }

    /// 取最新（seq 最大）且值有效的同名 Cookie。
    public func find(_ name: String, domainFilter: ((String) -> Bool)? = nil) -> String? {
        lock.lock()
        defer { lock.unlock() }

        var bestValue: String?
        var bestSeq = Int.min
        for key in order {
            guard let entry = entries[key] else { continue }
            guard entry.name == name, AuthConstants.isValidTokenValue(entry.value) else { continue }
            if let domainFilter, !domainFilter(entry.domain) { continue }
            if bestValue == nil || entry.seq > bestSeq {
                bestValue = entry.value
                bestSeq = entry.seq
            }
        }
        return bestValue
    }

    public func findServiceToken(_ sid: String = AuthConstants.defaultSid) -> String? {
        if let named = find("\(sid)_serviceToken") { return named }
        return find("serviceToken") { $0 == "mi.com" || $0.hasSuffix(".mi.com") }
    }

    /// 按插入顺序导出全部条目（仅供测试与诊断）。
    public func allEntries() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return order.compactMap { entries[$0] }
    }
}

// MARK: - 响应头与带 Cookie 的请求

public func authGetHeader(_ res: MiHttpResponse, _ name: String) -> String? {
    res.headers[name.lowercased()]
}

public func extractHeaderOrCookie(_ res: MiHttpResponse, _ jar: SimpleCookieJar, _ name: String) -> String {
    if let hdr = authGetHeader(res, name)?.trimmingCharacters(in: .whitespacesAndNewlines),
       AuthConstants.isValidTokenValue(hdr) {
        return hdr
    }
    return jar.find(name) ?? ""
}

/// 带 Cookie 罐的请求：补默认 UA、按主机附加 Cookie、手动处理跳转并消化 `Set-Cookie`。
@discardableResult
public func fetchWithJar(
    _ transport: MiHttpTransport,
    _ jar: SimpleCookieJar,
    _ url: String,
    method: String = "GET",
    headers: [String: String] = [:],
    body: String? = nil,
    responseType: String = "text",
    timeoutMs: Int? = nil
) async throws -> MiHttpResponse {
    guard let parsed = MiURL.parse(url) else {
        throw AuthError.message("Invalid URL: \(url)")
    }
    var allHeaders = headers
    let hasUserAgent = allHeaders.keys.contains { $0.lowercased() == "user-agent" }
    if !hasUserAgent {
        allHeaders["User-Agent"] = AuthConstants.defaultPassportUserAgent
    }
    let cookieHeader = jar.headerForHost(parsed.hostname)
    if !cookieHeader.isEmpty {
        allHeaders["Cookie"] = cookieHeader
    }
    let res = try await transport.request(
        MiHttpRequest(
            url: url,
            method: method,
            headers: allHeaders,
            body: body,
            redirect: "manual",
            responseType: responseType,
            timeoutMs: timeoutMs ?? 30_000
        )
    )
    jar.ingestSetCookies(res.setCookies, parsed.hostname)
    return res
}
