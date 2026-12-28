import Foundation

// MARK: - 小米 Passport 常量（与参考 `auth/constants.ts` 一致）

let DEFAULT_SID = "miothealth"
let DEFAULT_STS_CALLBACK = "https://sts-hlth.io.mi.com/healthapp/sts"
let ACCOUNT_DOMAIN = "https://account.xiaomi.com"
let DEFAULT_PASSPORT_UA =
    "APP/com.xiaomi.miwatch.pro APPV/3.49.1 iosPassportSDK/4.2.64 iOS/18.7.8 " +
    "MK/aVBob25lMTQsMw== DEVT/aVBob25l DEVS/aU9T BRA/QXBwbGU= L/en_US miHSTS"
let XIAOMI_JSON_PREFIX = "&&&START&&&"

// MARK: - 区域常量（对应参考 `miclient/types.ts`）

/// 小米健康云全部区域 shard。
let ALL_MI_REGIONS: [String] = ["cn", "sg", "us", "de", "ru", "i2"]

/// 归一化区域代码：已知代码直接返回；国家/地区码映射到对应 shard；未知回退 `sg`。
func normalizeMiRegion(_ code: String?) -> String {
    let c = (code ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if ALL_MI_REGIONS.contains(c) { return c }
    let countryMap: [String: String] = [
        "cn": "cn",
        "tw": "sg", "hk": "sg", "mo": "sg", "sg": "sg", "my": "sg", "id": "sg", "th": "sg",
        "vn": "sg", "ph": "sg", "jp": "sg", "kr": "sg", "au": "sg", "nz": "sg",
        "us": "us", "ca": "us", "mx": "us", "br": "us",
        "de": "de", "gb": "de", "uk": "de", "fr": "de", "es": "de", "it": "de", "nl": "de",
        "pl": "de", "at": "de", "be": "de", "ch": "de", "cz": "de", "dk": "de", "fi": "de",
        "gr": "de", "hu": "de", "ie": "de", "no": "de", "pt": "de", "ro": "de", "se": "de",
        "sk": "de",
        "ru": "ru",
        "in": "i2", "i2": "i2",
    ]
    return countryMap[c] ?? "sg"
}

/// 区域对应的健康云 host（`cn` → `hlth.io.mi.com`，其余 `<region>.hlth.io.mi.com`）。
func miHealthHost(_ region: String) -> String {
    let r = normalizeMiRegion(region)
    return r == "cn" ? "hlth.io.mi.com" : "\(r).hlth.io.mi.com"
}

// MARK: - Passport 工具函数

/// 去除小米 `&&&START&&&` JSON 前缀并 trim 首尾空白。
func stripXiaomiJsonPrefix(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix(XIAOMI_JSON_PREFIX) {
        let idx = trimmed.index(trimmed.startIndex, offsetBy: XIAOMI_JSON_PREFIX.count)
        return String(trimmed[idx...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return trimmed
}

/// 从原始 JSON 文本中提取 `nonce` 数字串（正则 `"nonce"\s*:\s*"?(-?\d+)"?`），保留大整数精度。
func extractRawNonce(_ rawJsonText: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: "\"nonce\"\\s*:\\s*\"?(-?\\d+)\"?") else {
        return ""
    }
    let ns = rawJsonText as NSString
    guard let match = regex.firstMatch(in: rawJsonText, range: NSRange(location: 0, length: ns.length)),
          match.numberOfRanges > 1 else { return "" }
    return ns.substring(with: match.range(at: 1))
}

/// 把 Passport 相对路径补全为 `https://account.xiaomi.com/...`。
func absAccountUrl(_ url: String) -> String {
    if url.hasPrefix("http://") || url.hasPrefix("https://") { return url }
    return "\(ACCOUNT_DOMAIN)\(url.hasPrefix("/") ? "" : "/")\(url)"
}

/// 归一化 Cookie domain（trim、小写、去前导点）。
func normalizeCookieDomain(_ domain: String) -> String {
    let d = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return d.hasPrefix(".") ? String(d.dropFirst()) : d
}

/// 非空且不为 `EXPIRED` 的 token 视为有效。
func isValidTokenValue(_ val: String?) -> Bool {
    let trimmed = (val ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmed.isEmpty && trimmed.uppercased() != "EXPIRED"
}

/// 仅允许 HTTPS 的 Xiaomi / Mi 域。
func isAllowedXiaomiHost(_ url: String) -> Bool {
    guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(),
          scheme == "https", let host = parsed.host?.lowercased() else {
        return false
    }
    return host == "xiaomi.com" || host.hasSuffix(".xiaomi.com")
        || host == "mi.com" || host.hasSuffix(".mi.com")
}

/// 解析 Passport JSON（去前缀后必须为对象），失败抛 `MiAuthError.api`。
func parsePassportJson(_ res: MiHttpResponse, _ context: String) throws -> [String: Any] {
    let raw = stripXiaomiJsonPrefix(res.text)
    if let data = raw.data(using: .utf8),
       let json = try? JSONSerialization.jsonObject(with: data),
       let obj = json as? [String: Any] {
        return obj
    }
    let snippet = String(raw.prefix(120))
    throw MiAuthError.api(
        code: res.status,
        message: "Xiaomi Passport returned unexpected response for \(context) (HTTP \(res.status)): \(snippet)"
    )
}

// MARK: - 区域解析

/// 从 STS URL 中提取区域：优先 `p_idc`（数据中心）→ `p_ur`（注册国家）→ host 后缀。
func extractRegionFromUrl(_ url: String) -> String? {
    guard let parsedURL = URL(string: url),
          let comps = URLComponents(url: parsedURL, resolvingAgainstBaseURL: false) else {
        return nil
    }
    let items = comps.queryItems ?? []
    func param(_ name: String) -> String? {
        items.first { $0.name == name }?.value
    }
    if let pIdc = param("p_idc"), !pIdc.isEmpty {
        let lower = pIdc.lowercased()
        if lower.contains("china") { return "cn" }
        if lower.contains("singapore") { return "sg" }
        if lower.contains("germany") || lower.contains("europe") { return "de" }
        if lower.contains("russia") { return "ru" }
        if lower.contains("india") { return "i2" }
        if lower.range(of: "\\bus\\b|united\\s*states|america|oregon", options: .regularExpression) != nil {
            return "us"
        }
    }
    if let pUr = param("p_ur"), !pUr.isEmpty {
        return pUr
    }
    let host = (parsedURL.host ?? "").lowercased()
    if host == "hlth.io.mi.com" { return "cn" }
    if let regex = try? NSRegularExpression(pattern: "^([a-z0-9]+)\\.hlth\\.io\\.mi\\.com$"),
       let m = regex.firstMatch(in: host, range: NSRange(location: 0, length: (host as NSString).length)),
       let range = Range(m.range(at: 1), in: host) {
        let sub = String(host[range])
        if ALL_MI_REGIONS.contains(sub) { return sub }
    }
    return nil
}

// MARK: - HTTP 辅助

/// 取小写 header。
func getHeader(_ res: MiHttpResponse, _ name: String) -> String? {
    res.headers[name.lowercased()]
}

/// 优先取响应头（若为有效 token），否则回退 CookieJar 中的同名 Cookie。
func extractHeaderOrCookie(_ res: MiHttpResponse, _ jar: SimpleCookieJar, _ name: String) -> String {
    let hdr = getHeader(res, name)?.trimmingCharacters(in: .whitespacesAndNewlines)
    if isValidTokenValue(hdr), let hdr = hdr { return hdr }
    return jar.find(name) ?? ""
}
