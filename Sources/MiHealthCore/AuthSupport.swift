import Foundation

// MARK: - JavaScript 数值语义

/// 与 JavaScript `Number(...)` / `String(number)` 对齐的转换工具。
///
/// Passport 返回的 JSON 里 `code`、`userId`、`nonce` 既可能是数字也可能是字符串，
/// 原版统一用 `Number(x)` 与 `String(x)` 归一化；Swift 的 `Int(_:)` / `String(describing:)`
/// 语义不同（不接受十六进制、不接受空白、整数字符串格式不同），必须显式对齐。
public enum JsNumber {
    /// 等价于 `String(number)`。
    public static func toString(_ value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value > 0 ? "Infinity" : "-Infinity" }
        if value == 0 { return "0" }
        if value.rounded() == value && abs(value) < 1e21 {
            return String(format: "%.0f", value)
        }
        return String(value)
    }

    /// 等价于 `Number(string)`；无法解析时返回 `NaN`。
    public static func parse(_ text: String) -> Double {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return 0 }
        if t == "Infinity" || t == "+Infinity" { return .infinity }
        if t == "-Infinity" { return -.infinity }
        if t.count > 2, t.hasPrefix("0x") || t.hasPrefix("0X") {
            guard let v = UInt64(t.dropFirst(2), radix: 16) else { return .nan }
            return Double(v)
        }
        // 只接受十进制字面量：Swift 的 Double(_:) 还会接受 "inf"/"nan"，而 JS 不接受。
        let pattern = "^[+-]?(\\d+\\.?\\d*|\\.\\d+)([eE][+-]?\\d+)?$"
        guard t.range(of: pattern, options: .regularExpression) != nil else { return .nan }
        return Double(t) ?? .nan
    }
}

// MARK: - MiJSON 的 JS 语义

public extension MiJSON {
    /// 等价于 `String(value)`。
    func jsString() -> String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return JsNumber.toString(n)
        case .string(let s): return s
        case .array(let items): return items.map { $0.jsString() }.joined(separator: ",")
        case .object: return "[object Object]"
        }
    }

    /// 等价于 `Number(value)`。
    func jsNumber() -> Double {
        switch self {
        case .null: return 0
        case .bool(let b): return b ? 1 : 0
        case .number(let n): return n
        case .string(let s): return JsNumber.parse(s)
        case .array: return JsNumber.parse(jsString())
        case .object: return .nan
        }
    }

    /// 等价于 JS 真值判断（`if (obj.location)`）。
    var isTruthy: Bool {
        switch self {
        case .null: return false
        case .bool(let b): return b
        case .number(let n): return !n.isNaN && n != 0
        case .string(let s): return !s.isEmpty
        case .array, .object: return true
        }
    }

    /// 取字段；缺失或 `null` 都视为 nullish（对应 `obj.x ?? fallback`）。
    func value(forKey key: String) -> MiJSON? {
        guard let v = self[key], !v.isNull else { return nil }
        return v
    }

    /// `String(obj.x ?? '')`。
    func string(forKey key: String) -> String {
        value(forKey: key)?.jsString() ?? ""
    }

    /// `Number(obj.x ?? fallback)`。
    func number(forKey key: String, fallback: Double) -> Double {
        guard let v = value(forKey: key) else { return fallback }
        return v.jsNumber()
    }

    /// `obj.x` 的真值判断。
    func isTruthy(forKey key: String) -> Bool {
        value(forKey: key)?.isTruthy ?? false
    }
}

// MARK: - 百分号编码

public enum JsEncoding {
    private static func isFormSafe(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
            || b == 0x2A || b == 0x2D || b == 0x2E || b == 0x5F
    }

    private static func isUriComponentSafe(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
            || b == 0x2D || b == 0x5F || b == 0x2E || b == 0x21 || b == 0x7E
            || b == 0x2A || b == 0x27 || b == 0x28 || b == 0x29
    }

    /// `application/x-www-form-urlencoded` 序列化（`URLSearchParams.toString()` 的单值编码）。
    public static func formEncode(_ text: String) -> String {
        var out = ""
        for b in Array(text.utf8) {
            if b == 0x20 {
                out.append("+")
            } else if isFormSafe(b) {
                out.append(Character(UnicodeScalar(b)))
            } else {
                out += String(format: "%%%02X", b)
            }
        }
        return out
    }

    /// 等价于 `encodeURIComponent`。
    public static func encodeURIComponent(_ text: String) -> String {
        var out = ""
        for b in Array(text.utf8) {
            if isUriComponentSafe(b) {
                out.append(Character(UnicodeScalar(b)))
            } else {
                out += String(format: "%%%02X", b)
            }
        }
        return out
    }

    private static func hexValue(_ b: UInt8) -> UInt8? {
        switch b {
        case 0x30...0x39: return b - 0x30
        case 0x41...0x46: return b - 0x41 + 10
        case 0x61...0x66: return b - 0x61 + 10
        default: return nil
        }
    }

    /// 宽松百分号解码；非法序列原样保留。
    public static func percentDecode(_ text: String, plusAsSpace: Bool) -> String {
        let src = Array(text.utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(src.count)
        var i = 0
        while i < src.count {
            let b = src[i]
            if b == 0x2B, plusAsSpace {
                bytes.append(0x20)
                i += 1
                continue
            }
            if b == 0x25, i + 2 < src.count,
               let hi = hexValue(src[i + 1]), let lo = hexValue(src[i + 2]) {
                bytes.append(hi << 4 | lo)
                i += 3
                continue
            }
            bytes.append(b)
            i += 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

// MARK: - URLSearchParams

/// 与浏览器 `URLSearchParams` 语义一致的有序键值表。
///
/// 顺序很重要：原版把 `new URLSearchParams({...}).toString()` 直接拼进 URL 或请求体，
/// Swift 字典无序，必须用有序数组承载。
public struct MiFormParams: Sendable, Equatable {
    public struct Pair: Sendable, Equatable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    private var pairs: [Pair]

    public init() {
        pairs = []
    }

    public init(_ ordered: [(String, String)]) {
        pairs = ordered.map { Pair(name: $0.0, value: $0.1) }
    }

    public var count: Int { pairs.count }

    public func get(_ name: String) -> String? {
        pairs.first { $0.name == name }?.value
    }

    public func has(_ name: String) -> Bool {
        pairs.contains { $0.name == name }
    }

    /// 追加键值（`append` 语义，允许重名）。
    public mutating func append(_ name: String, _ value: String) {
        pairs.append(Pair(name: name, value: value))
    }

    /// `URLSearchParams.set`：更新第一个同名项的值并移除其余同名项；不存在则追加到末尾。
    public mutating func set(_ name: String, _ value: String) {
        if let idx = pairs.firstIndex(where: { $0.name == name }) {
            pairs[idx] = Pair(name: name, value: value)
            var i = idx + 1
            while i < pairs.count {
                if pairs[i].name == name { pairs.remove(at: i) } else { i += 1 }
            }
        } else {
            pairs.append(Pair(name: name, value: value))
        }
    }

    public func toString() -> String {
        pairs
            .map { JsEncoding.formEncode($0.name) + "=" + JsEncoding.formEncode($0.value) }
            .joined(separator: "&")
    }

    /// 解析查询串；`+` 视为空格。
    public static func parse(query: String) -> MiFormParams {
        var out = MiFormParams()
        guard !query.isEmpty else { return out }
        for part in query.split(separator: "&", omittingEmptySubsequences: true) {
            let text = String(part)
            if let eq = text.firstIndex(of: "=") {
                let name = String(text[text.startIndex..<eq])
                let value = String(text[text.index(after: eq)...])
                out.append(
                    JsEncoding.percentDecode(name, plusAsSpace: true),
                    JsEncoding.percentDecode(value, plusAsSpace: true)
                )
            } else {
                out.append(JsEncoding.percentDecode(text, plusAsSpace: true), "")
            }
        }
        return out
    }

    public static func == (lhs: MiFormParams, rhs: MiFormParams) -> Bool {
        lhs.pairs == rhs.pairs
    }
}

// MARK: - URL

/// 与 WHATWG `URL` 足够对齐的绝对 URL 表示。
///
/// 原版依赖 `new URL(x).hostname` / `searchParams` / `new URL(location, base).toString()`；
/// Foundation 的 `URL` 在大小写归一化、默认端口剔除与相对解析上与 WHATWG 不完全一致，
/// 这里显式实现需要的部分，保证主机白名单与区域识别逐字符一致。
public struct MiURL: Sendable, Equatable {
    public var scheme: String
    public var userInfo: String?
    public var host: String
    public var port: Int?
    public var path: String
    public var query: String?
    public var fragment: String?

    public init(
        scheme: String,
        userInfo: String? = nil,
        host: String,
        port: Int? = nil,
        path: String,
        query: String? = nil,
        fragment: String? = nil
    ) {
        self.scheme = scheme
        self.userInfo = userInfo
        self.host = host
        self.port = port
        self.path = path
        self.query = query
        self.fragment = fragment
    }

    /// 解析绝对 URL；缺少 scheme 或主机时返回 nil（等价于 `new URL` 抛错）。
    public static func parse(_ text: String) -> MiURL? {
        let chars = Array(text)
        guard let colon = chars.firstIndex(of: ":") else { return nil }
        let schemeRaw = String(chars[0..<colon])
        guard let first = schemeRaw.first, first.isLetter,
              schemeRaw.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." })
        else { return nil }

        var i = colon + 1
        guard i + 1 < chars.count, chars[i] == "/", chars[i + 1] == "/" else { return nil }
        i += 2

        var authority = ""
        while i < chars.count, chars[i] != "/", chars[i] != "?", chars[i] != "#" {
            authority.append(chars[i])
            i += 1
        }
        var path = ""
        while i < chars.count, chars[i] != "?", chars[i] != "#" {
            path.append(chars[i])
            i += 1
        }
        var query: String?
        if i < chars.count, chars[i] == "?" {
            i += 1
            var q = ""
            while i < chars.count, chars[i] != "#" {
                q.append(chars[i])
                i += 1
            }
            query = q
        }
        var fragment: String?
        if i < chars.count, chars[i] == "#" {
            i += 1
            var f = ""
            while i < chars.count {
                f.append(chars[i])
                i += 1
            }
            fragment = f
        }

        var userInfo: String?
        var hostPort = authority
        if let at = authority.lastIndex(of: "@") {
            userInfo = String(authority[authority.startIndex..<at])
            hostPort = String(authority[authority.index(after: at)...])
        }

        var host = hostPort
        var port: Int?
        if let colonIdx = hostPort.lastIndex(of: ":") {
            let portText = String(hostPort[hostPort.index(after: colonIdx)...])
            let hostPart = String(hostPort[hostPort.startIndex..<colonIdx])
            if !portText.isEmpty, portText.allSatisfy({ $0.isASCII && $0.isNumber }),
               let p = Int(portText), !hostPart.contains("[") {
                host = hostPart
                port = p
            }
        }
        guard !host.isEmpty else { return nil }

        let scheme = schemeRaw.lowercased()
        if let p = port, (scheme == "http" && p == 80) || (scheme == "https" && p == 443) {
            port = nil
        }

        return MiURL(
            scheme: scheme,
            userInfo: userInfo,
            host: host.lowercased(),
            port: port,
            path: normalizePath(path.isEmpty ? "/" : path),
            query: query,
            fragment: fragment
        )
    }

    /// 等价于 `new URL(reference, base)`。
    public static func resolve(_ reference: String, base: MiURL) -> MiURL? {
        if reference.isEmpty {
            var copy = base
            copy.fragment = nil
            return copy
        }
        if let absolute = parse(reference) { return absolute }
        if reference.hasPrefix("//") {
            return parse(base.scheme + ":" + reference)
        }

        let chars = Array(reference)
        var i = 0
        var pathPart = ""
        while i < chars.count, chars[i] != "?", chars[i] != "#" {
            pathPart.append(chars[i])
            i += 1
        }
        var query: String?
        if i < chars.count, chars[i] == "?" {
            i += 1
            var q = ""
            while i < chars.count, chars[i] != "#" {
                q.append(chars[i])
                i += 1
            }
            query = q
        }
        var fragment: String?
        if i < chars.count, chars[i] == "#" {
            i += 1
            var f = ""
            while i < chars.count {
                f.append(chars[i])
                i += 1
            }
            fragment = f
        }

        var out = base
        out.fragment = fragment
        if pathPart.isEmpty {
            if query != nil { out.query = query }
            return out
        }
        if pathPart.hasPrefix("/") {
            out.path = normalizePath(pathPart)
        } else {
            let basePath = base.path
            let dir: String
            if let slash = basePath.lastIndex(of: "/") {
                dir = String(basePath[basePath.startIndex...slash])
            } else {
                dir = "/"
            }
            out.path = normalizePath(dir + pathPart)
        }
        out.query = query
        return out
    }

    public func absoluteString() -> String {
        var out = scheme + "://"
        if let userInfo { out += userInfo + "@" }
        out += host
        if let port { out += ":\(port)" }
        out += path
        if let query { out += "?" + query }
        if let fragment { out += "#" + fragment }
        return out
    }

    /// `url.hostname`（已小写化）。
    public var hostname: String { host }

    /// `url.searchParams.get(name)`。
    public func queryValue(_ name: String) -> String? {
        guard let query else { return nil }
        return MiFormParams.parse(query: query).get(name)
    }

    /// 替换 `pathname`。
    public func settingPath(_ newPath: String) -> MiURL {
        var copy = self
        copy.path = MiURL.normalizePath(newPath)
        return copy
    }

    /// 用 `URLSearchParams` 重写 `search`（等价于修改 `url.searchParams` 后 `toString()`）。
    public func settingSearchParams(_ params: MiFormParams) -> MiURL {
        var copy = self
        copy.query = params.toString()
        return copy
    }

    /// RFC 3986 §5.2.4 `remove_dot_segments`。
    static func normalizePath(_ path: String) -> String {
        let leadingSlash = path.hasPrefix("/")
        let segments = path.split(separator: "/", omittingEmptySubsequences: false).map { String($0) }
        var out: [String] = []
        for (index, segment) in segments.enumerated() {
            if segment == "." { continue }
            if segment == ".." {
                if !out.isEmpty { out.removeLast() }
                continue
            }
            if segment.isEmpty {
                if index == segments.count - 1 { out.append("") }
                continue
            }
            out.append(segment)
        }
        var result = out.joined(separator: "/")
        if leadingSlash, !result.hasPrefix("/") { result = "/" + result }
        if result.isEmpty { result = leadingSlash ? "/" : "" }
        return result
    }
}

// MARK: - HTTP 日期

public enum AuthDateParsing {
    private static let patterns = [
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEE, dd-MMM-yyyy HH:mm:ss zzz",
        "EEE MMM dd HH:mm:ss yyyy",
        "EEE, dd MMM yyyy HH:mm:ss",
        "yyyy-MM-dd'T'HH:mm:ssXXXXX",
        "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
    ]

    /// 等价于 `Date.parse(text)`；无法解析时返回 nil（对应 `NaN`）。
    public static func parseMs(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for pattern in patterns {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = pattern
            if let date = formatter.date(from: trimmed) {
                return date.timeIntervalSince1970 * 1000.0
            }
        }
        return nil
    }
}

// MARK: - 可注入的时钟与设备号

/// 登录流程依赖当前时间（`_dc` 防缓存参数、Cookie 过期判断、挑战 TTL）与随机设备号。
/// 测试需要确定性，因此集中在此处注入；默认实现走系统时钟与系统随机数。
public enum AuthHooks {
    nonisolated(unsafe) public static var nowMs: @Sendable () -> Int64 = {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    nonisolated(unsafe) public static var generateDeviceId: @Sendable () -> String = {
        (try? XiaomiCrypto.generateDeviceId()) ?? "wb_000000000000000000000000"
    }
}

// MARK: - Set-Cookie 列表拆分

/// 原版 `splitSetCookieHeaders` 接受数组；Swift 侧逐条拆分后合并。
public func splitSetCookieHeaderList(_ headers: [String]) -> [String] {
    headers.flatMap { splitSetCookieHeaders($0) }
}
