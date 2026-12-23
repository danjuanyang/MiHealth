import Foundation

/// 强类型 JSON 值，避免跨并发边界传递 `Any`。
public enum MiJSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([MiJSON])
    case object([(String, MiJSON)])

    public subscript(key: String) -> MiJSON? {
        if case .object(let pairs) = self {
            return pairs.first { $0.0 == key }?.1
        }
        return nil
    }

    public var arrayValue: [MiJSON]? {
        if case .array(let items) = self { return items }
        return nil
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var intValue: Int? {
        if case .number(let n) = self { return Int(n) }
        if case .string(let s) = self { return Int(s) }
        return nil
    }

    public var doubleValue: Double? {
        if case .number(let n) = self { return n }
        if case .string(let s) = self { return Double(s) }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public static func == (lhs: MiJSON, rhs: MiJSON) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.number(let a), .number(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.array(let a), .array(let b)): return a == b
        case (.object(let a), .object(let b)):
            guard a.count == b.count else { return false }
            return zip(a, b).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }
}

extension MiJSON {
    public static func object(_ dict: [String: MiJSON]) -> MiJSON {
        .object(dict.sorted { $0.0 < $1.0 }.map { ($0, $1) })
    }

    /// 按声明顺序序列化为 JSON 字符串，不转义斜杠。
    public func jsonString() -> String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            if n.isFinite && n.rounded() == n && abs(n) < 9e15 {
                return String(Int64(n))
            }
            return String(n)
        case .string(let s):
            let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
                .replacingOccurrences(of: "\t", with: "\\t")
            return "\"\(escaped)\""
        case .array(let items):
            return "[" + items.map { $0.jsonString() }.joined(separator: ",") + "]"
        case .object(let pairs):
            return "{" + pairs.map { "\"\($0.0)\":\($0.1.jsonString())" }.joined(separator: ",") + "}"
        }
    }

    public static func parse(_ text: String) -> MiJSON? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return fromFoundation(obj)
    }

    private static func fromFoundation(_ value: Any) -> MiJSON {
        if value is NSNull { return .null }
        // NSNumber 可桥接为 Bool，必须用 CoreFoundation 类型 ID 区分 JSON 布尔与数字。
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return .bool(n.boolValue)
            }
            return .number(n.doubleValue)
        }
        if let s = value as? String { return .string(s) }
        if let arr = value as? [Any] { return .array(arr.map(fromFoundation)) }
        if let dict = value as? [String: Any] {
            return .object(dict.sorted { $0.0 < $1.0 }.map { ($0.0, fromFoundation($0.1)) })
        }
        return .null
    }
}

public struct MiCredentials: Codable, Sendable, Equatable {
    public var userId: String
    public var ssecurity: String
    public var serviceToken: String
    public var passToken: String
    public var deviceId: String
    public var region: String
    public var cUserId: String?

    public init(
        userId: String,
        ssecurity: String,
        serviceToken: String,
        passToken: String,
        deviceId: String,
        region: String = "cn",
        cUserId: String? = nil
    ) {
        self.userId = userId
        self.ssecurity = ssecurity
        self.serviceToken = serviceToken
        self.passToken = passToken
        self.deviceId = deviceId
        self.region = region
        self.cUserId = cUserId
    }
}

public struct RawFitnessEntry: Codable, Sendable, Equatable {
    public var key: String?
    public var time: Int
    public var value: String
    public var sid: String?
    public var zoneOffset: Double?

    public init(key: String? = nil, time: Int, value: String, sid: String? = nil, zoneOffset: Double? = nil) {
        self.key = key
        self.time = time
        self.value = value
        self.sid = sid
        self.zoneOffset = zoneOffset
    }
}

public struct RawSportRecord: Codable, Sendable, Equatable {
    public var key: String
    public var category: String?
    public var time: Int
    public var value: String
    public var sid: String?
    public var zoneOffset: Double?

    public init(key: String, category: String? = nil, time: Int, value: String, sid: String? = nil, zoneOffset: Double? = nil) {
        self.key = key
        self.category = category
        self.time = time
        self.value = value
        self.sid = sid
        self.zoneOffset = zoneOffset
    }
}

public enum MiAuthExpiredError: Error, CustomStringConvertible {
    case expired(String)
    public var description: String {
        switch self {
        case .expired(let msg): return "MiAuthExpiredError: \(msg)"
        }
    }
    /// 原始错误文案（对应原版 `err.message`）。
    public var message: String {
        switch self {
        case .expired(let msg): return msg
        }
    }
}

/// 与原项目 `miclient/types.ts` 的 `ALL_MI_REGIONS` 对应。
public let allMiRegions: [String] = ["cn", "sg", "us", "de", "ru", "i2"]

/// 与原项目 `normalizeMiRegion` 对应：把注册国家/地区映射到实际数据分片。
public func normalizeMiRegion(_ code: String?) -> String {
    let c = (code ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if allMiRegions.contains(c) { return c }
    let countryMap: [String: String] = [
        "cn": "cn",
        "tw": "sg", "hk": "sg", "mo": "sg", "sg": "sg", "my": "sg", "id": "sg",
        "th": "sg", "vn": "sg", "ph": "sg", "jp": "sg", "kr": "sg", "au": "sg", "nz": "sg",
        "us": "us", "ca": "us", "mx": "us", "br": "us",
        "de": "de", "gb": "de", "uk": "de", "fr": "de", "es": "de", "it": "de", "nl": "de",
        "at": "de", "be": "de", "ch": "de", "cz": "de", "dk": "de", "fi": "de", "gr": "de",
        "hu": "de", "ie": "de", "no": "de", "pl": "de", "pt": "de", "ro": "de", "se": "de", "sk": "de",
        "ru": "ru",
        "in": "i2", "i2": "i2",
    ]
    return countryMap[c] ?? "sg"
}

/// 与原项目 `miHealthHost` 对应。
public func miHealthHost(_ region: String) -> String {
    let r = normalizeMiRegion(region)
    return r == "cn" ? "hlth.io.mi.com" : "\(r).hlth.io.mi.com"
}

/// 与原项目 `miclient/client.ts` 的 `MiDataClient` 对应；中国区账号为默认配置。
public final class MiDataClient: @unchecked Sendable {
    private static let authKey = "rwelJuWBFJxmbMKD"
    private static let defaultDataUA =
        "APP/com.xiaomi.miwatch.pro APPV/3.49.1 iosPassportSDK/4.2.64 iOS/18.7.8 " +
        "MK/aVBob25lMTQsMw== DEVT/aVBob25l DEVS/aU9T BRA/QXBwbGU= L/en_US miHSTS"
    private static let maxConcurrentRequests = 6
    private static let transientStatuses: Set<Int> = [408, 429, 500, 502, 503, 504]

    public let healthHost: String
    private let credentials: MiCredentials
    private let transport: MiHttpTransport
    private let timeoutMs: Int

    private let slotLock = NSLock()
    private var activeRequests = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(
        credentials: MiCredentials,
        transport: MiHttpTransport = URLSessionMiHttpTransport(),
        timeoutMs: Int = 30_000
    ) {
        self.credentials = credentials
        self.transport = transport
        self.timeoutMs = timeoutMs
        self.healthHost = MiDataClient.host(for: credentials.region)
    }

    public static func host(for region: String) -> String {
        miHealthHost(region)
    }

    private func acquireSlot() async {
        await withCheckedContinuation { continuation in
            slotLock.lock()
            if activeRequests < MiDataClient.maxConcurrentRequests {
                activeRequests += 1
                slotLock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                slotLock.unlock()
            }
        }
    }

    private func releaseSlot() {
        slotLock.lock()
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            slotLock.unlock()
            next.resume()
        } else {
            activeRequests = max(0, activeRequests - 1)
            slotLock.unlock()
        }
    }

    private func cookieHeader() -> String {
        let identity = credentials.cUserId != nil
            ? "cUserId=\(credentials.cUserId!)"
            : "userId=\(credentials.userId)"
        return [
            "serviceToken=\(credentials.serviceToken)",
            identity,
            "PassportDeviceId=\(credentials.deviceId)",
            "locale=en",
            "auth_key=\(MiDataClient.authKey)",
        ].joined(separator: "; ")
    }

    public static func isRetryableNetworkError(_ message: String) -> Bool {
        let pattern = "\\[timeout\\]|\\[network\\]|timeout|timed out|abort|network|fetch|econnreset|econnrefused|ehostunreach|enetunreach|etimedout|socket|unknownhost|connectexception|eofexception|streamreset|unable to resolve host|connection (reset|lost|closed|aborted)|cannot connect|offline|empty response|http (408|429|500|502|503|504)"
        return message.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    @discardableResult
    public func encryptedPost(
        path: String,
        payload: MiJSON,
        signPath: String? = nil
    ) async throws -> MiJSON {
        let maxAttempts = timeoutMs > 5_000 ? 3 : 1
        var lastError: Error = MiHttpError.network("No attempt made")
        for attempt in 1...maxAttempts {
            do {
                return try await encryptedPostOnce(
                    path: path,
                    plaintext: payload.jsonString(),
                    signPath: signPath ?? path
                )
            } catch {
                lastError = error
                guard attempt < maxAttempts,
                      let miErr = error as? MiHttpError,
                      MiDataClient.isRetryableNetworkError(miErr.description) else {
                    throw error
                }
                let baseDelay = 300 * (1 << (attempt - 1))
                let jitter = Int.random(in: 0..<200)
                try await Task.sleep(nanoseconds: UInt64(baseDelay + jitter) * 1_000_000)
            }
        }
        throw lastError
    }

    private func encryptedPostOnce(path: String, plaintext: String, signPath: String) async throws -> MiJSON {
        await acquireSlot()
        defer { releaseSlot() }

        let encrypted = try XiaomiCrypto.buildEncryptedRequest(
            path: signPath,
            ssecurity: credentials.ssecurity,
            plaintext: plaintext
        )
        let form = [
            "_nonce=\(MiDataClient.urlEncode(encrypted.nonce))",
            "data=\(MiDataClient.urlEncode(encrypted.data))",
            "rc4_hash__=\(MiDataClient.urlEncode(encrypted.rc4Hash))",
            "signature=\(MiDataClient.urlEncode(encrypted.signature))",
        ].joined(separator: "&")

        let res = try await transport.request(
            MiHttpRequest(
                url: "https://\(healthHost)\(path)",
                method: "POST",
                headers: [
                    "Content-Type": "application/x-www-form-urlencoded",
                    "User-Agent": MiDataClient.defaultDataUA,
                    "Cookie": cookieHeader(),
                ],
                body: form,
                redirect: "follow",
                responseType: "text",
                timeoutMs: timeoutMs
            )
        )

        let bodyText = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.status == 401 || res.status == 403 {
            throw MiAuthExpiredError.expired("Mi cloud rejected session (HTTP \(res.status))")
        }
        if !res.ok {
            let prefix = MiDataClient.transientStatuses.contains(res.status) ? "[network] Transient " : ""
            throw MiHttpError.network("\(prefix)Mi cloud HTTP \(res.status): \(bodyText.prefix(160))")
        }
        if bodyText.isEmpty {
            throw MiHttpError.network("[network] Transient Mi cloud empty response (HTTP 200)")
        }

        // 某些云端错误在 HTTP 200 直接返回明文 JSON。
        if bodyText.hasPrefix("{"), let plain = MiJSON.parse(bodyText), plain["code"] != nil {
            try MiDataClient.checkApiCode(plain)
            return plain
        }

        let decrypted: String
        do {
            decrypted = try XiaomiCrypto.decryptMiResponseText(
                signedNonce: encrypted.signedNonce,
                responseBase64: bodyText
            )
        } catch {
            if bodyText.hasPrefix("<") || bodyText.lowercased().contains("login") {
                throw MiAuthExpiredError.expired("Mi cloud returned login/HTML body; session expired.")
            }
            throw MiHttpError.network("Failed to decrypt Mi response: \(error)")
        }
        guard let parsed = MiJSON.parse(decrypted),
              case .object = parsed else {
            throw MiAuthExpiredError.expired("Mi cloud decrypted response is not a JSON object; session expired.")
        }
        try MiDataClient.checkApiCode(parsed)
        return parsed
    }

    private static func checkApiCode(_ json: MiJSON) throws {
        let code = json["code"]?.intValue ?? 0
        if code != 0 {
            let msg = json["message"]?.stringValue ?? json["msg"]?.stringValue ?? "Mi error \(code)"
            if code == 401 || code == 403 || code == -1 ||
                msg.range(of: "auth|token|login|expired", options: [.regularExpression, .caseInsensitive]) != nil {
                throw MiAuthExpiredError.expired(msg)
            }
            throw MiHttpError.network("Mi API error (\(code)): \(msg)")
        }
    }

    private static func urlEncode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    // MARK: - 数据拉取

    public func fetchAllByTime(
        key: String,
        startSec: Int,
        endSec: Int,
        maxPages: Int = 80
    ) async throws -> [RawFitnessEntry] {
        var all: [RawFitnessEntry] = []
        var nextKey: String?
        for _ in 0..<maxPages {
            var payload: [(String, MiJSON)] = [
                ("key", .string(key)),
                ("start_time", .number(Double(startSec))),
                ("end_time", .number(Double(endSec))),
                ("reverse", .bool(true)),
            ]
            if let nextKey { payload.append(("next_key", .string(nextKey))) }
            let res = try await encryptedPost(
                path: "/app/v1/data/get_fitness_data_by_time",
                payload: .object(payload)
            )
            let list = res["result"]?["data_list"]?.arrayValue ?? []
            for item in list {
                guard let value = MiDataClient.valueString(item["value"]) else { continue }
                all.append(RawFitnessEntry(
                    key: item["key"]?.stringValue ?? key,
                    time: item["time"]?.intValue ?? 0,
                    value: value,
                    sid: item["sid"]?.stringValue,
                    zoneOffset: item["zone_offset"]?.doubleValue
                ))
            }
            let hasMore = res["result"]?["has_more"]?.boolValue ?? false
            let cursor = res["result"]?["next_key"]?.stringValue
            if !hasMore || cursor == nil || cursor == nextKey { break }
            nextKey = cursor
        }
        return all
    }

    /// 将大时间窗拆分为有界窗口并发拉取，避免单页约 2200 行上限与慢速串行分页。
    public func fetchAllByTimeChunked(
        key: String,
        startSec: Int,
        endSec: Int,
        chunkSec: Int = 86_400,
        concurrency: Int = 4,
        overlapSec: Int = 0
    ) async throws -> [RawFitnessEntry] {
        let chunk = max(3600, chunkSec)
        let overlap = max(0, min(chunk / 2, overlapSec))
        let workers = max(1, min(6, concurrency))
        let s = startSec
        let e = endSec
        if e - s <= chunk {
            return try await fetchAllByTime(key: key, startSec: s, endSec: e)
        }

        var builtChunks: [(Int, Int)] = []
        var cursor = e
        while cursor > s {
            var chunkStart = max(s, cursor - chunk - overlap)
            if overlap >= 3600 && chunkStart > s {
                chunkStart = max(s, (chunkStart / 3600) * 3600)
            }
            builtChunks.append((chunkStart, cursor))
            if chunkStart <= s { break }
            cursor -= chunk
        }
        let chunks = builtChunks

        var buckets = Array(repeating: [RawFitnessEntry](), count: chunks.count)
        try await withThrowingTaskGroup(of: [(Int, [RawFitnessEntry])].self) { group in
            for worker in 0..<min(workers, chunks.count) {
                group.addTask {
                    var idx = worker
                    var local: [(Int, [RawFitnessEntry])] = []
                    while idx < chunks.count {
                        let rows = try await self.fetchAllByTime(
                            key: key,
                            startSec: chunks[idx].0,
                            endSec: chunks[idx].1
                        )
                        local.append((idx, rows))
                        idx += workers
                    }
                    return local
                }
            }
            for try await local in group {
                for (idx, rows) in local {
                    buckets[idx] = rows
                }
            }
        }
        return buckets.flatMap { $0 }
    }

    public func fetchLatest(keys: [String], limit: Int = 60) async throws -> [RawFitnessEntry] {
        let params: [MiJSON] = keys.map { .object([("key", .string($0)), ("limit", .number(Double(limit)))]) }
        let res = try await encryptedPost(
            path: "/app/v1/data/get_latest_fitness_data",
            payload: .object([("params", .array(params))])
        )
        var results: [MiJSON] = []
        if let arr = res["result"]?.arrayValue {
            results = arr
        } else if let arr = res["result"]?["data_list"]?.arrayValue {
            results = arr
        }
        var out: [RawFitnessEntry] = []
        for item in results {
            if let subList = item["data_list"]?.arrayValue {
                for sub in subList {
                    guard let value = MiDataClient.valueString(sub["value"]) else { continue }
                    out.append(RawFitnessEntry(
                        key: sub["key"]?.stringValue ?? item["key"]?.stringValue,
                        time: sub["time"]?.intValue ?? 0,
                        value: value,
                        sid: sub["sid"]?.stringValue ?? item["sid"]?.stringValue,
                        zoneOffset: sub["zone_offset"]?.doubleValue ?? item["zone_offset"]?.doubleValue
                    ))
                }
            } else if let value = MiDataClient.valueString(item["value"]) {
                out.append(RawFitnessEntry(
                    key: item["key"]?.stringValue,
                    time: item["time"]?.intValue ?? 0,
                    value: value,
                    sid: item["sid"]?.stringValue,
                    zoneOffset: item["zone_offset"]?.doubleValue
                ))
            }
        }
        return out
    }

    public func fetchSportRecords(startSec: Int, endSec: Int, maxPages: Int = 10) async throws -> [RawSportRecord] {
        var all: [RawSportRecord] = []
        var nextKey: String?
        for _ in 0..<maxPages {
            var payload: [(String, MiJSON)] = [
                ("start_time", .number(Double(startSec))),
                ("end_time", .number(Double(endSec))),
                ("limit", .number(50)),
            ]
            if let nextKey { payload.append(("next_key", .string(nextKey))) }
            let res = try await encryptedPost(
                path: "/app/v1/data/get_sport_records_by_time",
                payload: .object(payload)
            )
            let list = res["result"]?["sport_records"]?.arrayValue ?? []
            for item in list {
                guard let value = MiDataClient.valueString(item["value"]) else { continue }
                all.append(RawSportRecord(
                    key: item["key"]?.stringValue ?? "workout",
                    category: item["category"]?.stringValue,
                    time: item["time"]?.intValue ?? 0,
                    value: value,
                    sid: item["sid"]?.stringValue,
                    zoneOffset: item["zone_offset"]?.doubleValue
                ))
            }
            let hasMore = res["result"]?["has_more"]?.boolValue ?? false
            let cursor = res["result"]?["next_key"]?.stringValue
            if !hasMore || cursor == nil || cursor == nextKey { break }
            nextKey = cursor
        }
        return all
    }

    private static func valueString(_ json: MiJSON?) -> String? {
        guard let json, !json.isNull else { return nil }
        if let s = json.stringValue { return s }
        return json.jsonString()
    }

    /// 读取当前账号的主穿戴设备型号（公开型号代码，不含 SN/MAC/DID）。
    public func fetchWearableModel() async throws -> String? {
        let res = try await encryptedPost(
            path: "/app/v1/source/get_source_list",
            payload: .object([("page_size", .number(20))])
        )
        let list = res["result"]?["list"]?.arrayValue ?? []
        return parsePrimaryWearableModel(list.map { RawMiSourceEntry(json: $0) })
    }
}
