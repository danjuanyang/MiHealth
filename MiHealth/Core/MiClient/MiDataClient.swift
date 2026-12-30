import Foundation

/// 可重试的数据面错误：`message` 与参考 `client.ts` 的 `Error.message` 对齐，
/// `isRetryableNetworkError` 依据 `message` 是否命中可重试模式决定是否重试。
struct MiRetryableError: Error, LocalizedError {
    let message: String
    let retryAfterMs: Int?
    var errorDescription: String? { message }

    init(message: String, retryAfterMs: Int? = nil) {
        self.message = message
        self.retryAfterMs = retryAfterMs
    }
}

/// 并发请求闸门（actor 保证并发安全），对应参考 `client.ts` 的 `MAX_CONCURRENT_REQUESTS = 6`。
actor RequestGate {
    private let maxConcurrent: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(maxConcurrent: Int) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    func acquire() async {
        if active < maxConcurrent {
            active += 1
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            waiters.append(cont)
        }
    }

    /// 释放一个槽位；若有等待者则直接移交槽位（active 不变）。
    func release() {
        if waiters.isEmpty {
            active = max(0, active - 1)
        } else {
            let next = waiters.removeFirst()
            next.resume()
        }
    }
}

/// 小米健康云加密数据客户端，逐行移植参考 `packages/core/src/miclient/client.ts`。
///
/// 重定向由 `MiHttpTransport`（`redirect: .follow`）处理；本客户端不自行跟随跳转。
final class MiDataClient: MiLatestFetching, @unchecked Sendable {
    static let maxConcurrentRequests = 6
    static let transientHttpStatuses: Set<Int> = [408, 429, 500, 502, 503, 504]

    let healthHost: String
    private let credentials: MiCredentials
    private let transport: MiHttpTransport
    private let timeoutMs: Int
    private let gate: RequestGate

    init(
        credentials: MiCredentials,
        transport: MiHttpTransport = URLSessionHttpTransport(),
        timeoutMs: Int = 30_000
    ) {
        self.credentials = credentials
        self.transport = transport
        self.timeoutMs = timeoutMs
        self.healthHost = miHealthHost(credentials.region)
        self.gate = RequestGate(maxConcurrent: MiDataClient.maxConcurrentRequests)
    }

    // MARK: - 错误分类

    /// 与参考 `isRetryableNetworkError` 等价的正则判断。
    private static let retryablePattern =
        "\\[timeout\\]|\\[network\\]|timeout|timed out|abort|network|fetch|econnreset|econnrefused|"
        + "ehostunreach|enetunreach|etimedout|socket|unknownhost|connectexception|eofexception|"
        + "streamreset|unable to resolve host|connection (reset|lost|closed|aborted)|cannot connect|"
        + "offline|empty response|http (408|429|500|502|503|504)"

    private static func matchesRetryable(_ message: String) -> Bool {
        message.range(of: retryablePattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 参考 `isRetryableNetworkError(_:)`：expired / api / cancelled 不可重试；
    /// `MiRetryableError` 与网络错误（NSError 描述带 `[timeout]`/`[network]` 前缀）按消息模式判断。
    static func isRetryableNetworkError(_ error: Error) -> Bool {
        if let auth = error as? MiAuthError {
            switch auth {
            case .expired, .api, .cancelled:
                return false
            case .network(let msg):
                return matchesRetryable(msg)
            }
        }
        if let retryable = error as? MiRetryableError {
            return matchesRetryable(retryable.message)
        }
        let nsError = error as NSError
        let desc = (nsError.userInfo[NSLocalizedDescriptionKey] as? String) ?? error.localizedDescription
        return matchesRetryable(desc)
    }

    /// 统一的错误文本（供 failedStreams / critical 聚合错误使用，对齐参考 Error.message）。
    static func errorMessage(_ error: Error) -> String {
        if let auth = error as? MiAuthError {
            switch auth {
            case .expired(let msg): return msg
            case .api(let code, let message): return "Mi API error (\(code)): \(message)"
            case .network(let msg): return msg
            case .cancelled: return "Cancelled"
            }
        }
        if let retryable = error as? MiRetryableError {
            return retryable.message
        }
        let nsError = error as NSError
        return (nsError.userInfo[NSLocalizedDescriptionKey] as? String) ?? error.localizedDescription
    }

    // MARK: - JSON 取值工具

    private static func isBoolNumber(_ n: NSNumber) -> Bool {
        String(cString: n.objCType) == "c"
    }

    private static func jsonInt(_ raw: Any?) -> Int? {
        guard let raw = raw, !(raw is NSNull) else { return nil }
        if let n = raw as? NSNumber {
            if isBoolNumber(n) { return nil }
            let d = n.doubleValue
            guard d.isFinite, abs(d) <= 9_007_199_254_740_991.0 else { return nil }
            return Int(d)
        }
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return nil }
            if let i = Int(t) { return i }
            if let d = Double(t), d.isFinite, abs(d) <= 9_007_199_254_740_991.0 { return Int(d) }
            return nil
        }
        return nil
    }

    private static func jsonDouble(_ raw: Any?) -> Double? {
        guard let raw = raw, !(raw is NSNull) else { return nil }
        if let n = raw as? NSNumber {
            if isBoolNumber(n) { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, let d = Double(t), d.isFinite else { return nil }
            return d
        }
        return nil
    }

    private static func jsonString(_ raw: Any?) -> String? {
        guard let raw = raw, !(raw is NSNull) else { return nil }
        if let s = raw as? String { return s }
        if let n = raw as? NSNumber {
            if isBoolNumber(n) { return n.boolValue ? "true" : "false" }
            return n.stringValue
        }
        return "\(raw)"
    }

    private static func jsonBool(_ raw: Any?) -> Bool? {
        guard let raw = raw, !(raw is NSNull) else { return nil }
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if t == "true" || t == "1" { return true }
            if t == "false" || t == "0" { return false }
        }
        return nil
    }

    /// 把 JSONSerialization 的混合类型结果（`[[String: Any]]` 或单个 `[String: Any]`）归一为字典数组。
    private static func jsonObjectArray(_ raw: Any?) -> [[String: Any]] {
        if let arr = raw as? [[String: Any]] { return arr }
        if let obj = raw as? [String: Any] { return [obj] }
        return []
    }

    /// 等价参考 `parseOptionalNum`：有限 number 或非空可解析字符串 → Int（用于 `zone_offset`）。
    private static func parseOptionalInt(_ raw: Any?) -> Int? {
        guard let d = jsonDouble(raw) else { return nil }
        guard d.isFinite, abs(d) <= 9_007_199_254_740_991.0 else { return nil }
        return Int(d)
    }

    /// 等价参考 `typeof v === 'string' ? v : JSON.stringify(v)`（紧凑序列化）。
    private static func stringifyValue(_ raw: Any) -> String? {
        if let s = raw as? String { return s }
        if raw is NSNull { return "null" }
        if let n = raw as? NSNumber, isBoolNumber(n) {
            return n.boolValue ? "true" : "false"
        }
        if JSONSerialization.isValidJSONObject(raw) {
            if let data = try? JSONSerialization.data(withJSONObject: raw, options: []),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
        }
        return "\(raw)"
    }

    private static func serializePayload(_ payload: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    // MARK: - Cookie / 请求构造

    private func buildCookieHeader() -> String {
        let identity: String
        if let cUserId = credentials.cUserId, !cUserId.isEmpty {
            identity = "cUserId=\(cUserId)"
        } else {
            identity = "userId=\(credentials.userId)"
        }
        return [
            "serviceToken=\(credentials.serviceToken)",
            identity,
            "PassportDeviceId=\(credentials.deviceId)",
            "locale=en",
            "auth_key=\(PassportAuth.dataAuthKey)",
        ].joined(separator: "; ")
    }

    // MARK: - 加密 POST（含重试）

    func encryptedPost(
        _ path: String,
        payload: [String: Any],
        signPath: String? = nil
    ) async throws -> [String: Any] {
        // 短探测请求（timeoutMs <= 5s）跳过重试等待。
        let maxAttempts = timeoutMs > 5_000 ? 3 : 1
        var lastError: Error?
        let effectiveSignPath = signPath ?? path

        for attempt in 1...maxAttempts {
            await gate.acquire()
            do {
                let result = try await encryptedPostOnce(
                    path: path, payload: payload, signPath: effectiveSignPath
                )
                await gate.release()
                return result
            } catch {
                await gate.release()
                lastError = error
                if attempt >= maxAttempts || !MiDataClient.isRetryableNetworkError(error) {
                    throw error
                }
                let retryAfterMs = (error as? MiRetryableError)?.retryAfterMs
                let baseDelay: Int
                if let ra = retryAfterMs, ra > 0 {
                    baseDelay = min(10_000, ra)
                } else {
                    baseDelay = 300 * (1 << (attempt - 1))
                }
                let jitter = Int.random(in: 0..<200)
                try? await Task<Never, Never>.sleep(nanoseconds: UInt64(baseDelay + jitter) * 1_000_000)
            }
        }
        throw lastError ?? MiAuthError.network("Mi cloud request failed")
    }

    private func encryptedPostOnce(
        path: String,
        payload: [String: Any],
        signPath: String
    ) async throws -> [String: Any] {
        let plaintext = MiDataClient.serializePayload(payload)
        let encrypted = MiCrypto.buildEncryptedRequest(
            path: signPath, ssecurity: credentials.ssecurity, plaintext: plaintext
        )
        let form = formEncode([
            ("_nonce", encrypted.nonce),
            ("data", encrypted.data),
            ("rc4_hash__", encrypted.rc4Hash),
            ("signature", encrypted.signature),
        ])

        let res = try await transport.request(MiHttpRequest(
            url: "https://\(healthHost)\(path)",
            method: "POST",
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "User-Agent": PassportAuth.dataUserAgent,
                "Cookie": buildCookieHeader(),
            ],
            body: form,
            redirect: .follow,
            responseType: .text,
            timeoutMs: timeoutMs
        ))

        let bodyText = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.status == 401 || res.status == 403 {
            throw MiAuthError.expired("Mi cloud rejected session (HTTP \(res.status))")
        }
        if !res.ok {
            let prefix = MiDataClient.transientHttpStatuses.contains(res.status) ? "Transient " : ""
            var retryAfterMs: Int? = nil
            if res.status == 429 {
                retryAfterMs = MiDataClient.parseRetryAfterMs(res)
            }
            throw MiRetryableError(
                message: "\(prefix)Mi cloud HTTP \(res.status): \(String(bodyText.prefix(160)))",
                retryAfterMs: retryAfterMs
            )
        }
        if bodyText.isEmpty {
            throw MiRetryableError(message: "Transient Mi cloud empty response (HTTP 200)")
        }

        // 部分小米云错误在 HTTP 200 直接返回未加密 JSON（如无效 serviceToken）。
        if bodyText.hasPrefix("{") {
            if let data = bodyText.data(using: .utf8),
               let rawObj = try? JSONSerialization.jsonObject(with: data),
               let plainObj = rawObj as? [String: Any],
               plainObj["code"] != nil && !(plainObj["code"] is NSNull) {
                try MiDataClient.checkMiApiCode(plainObj)
                return plainObj
            }
        }

        // 解密：非法 Base64 与参考 `decryptMiResponseText` 抛错语义一致。
        let cleanedBase64 = bodyText.filter { !$0.isWhitespace }
        if !cleanedBase64.isEmpty, Data(base64Encoded: cleanedBase64) == nil {
            if bodyText.hasPrefix("<") || bodyText.lowercased().contains("login") {
                throw MiAuthError.expired("Mi cloud returned login/HTML body; session expired.")
            }
            throw MiRetryableError(message: "Failed to decrypt Mi response: Invalid Base64 body")
        }
        let decrypted = MiCrypto.decryptMiResponseText(
            signedNonce: encrypted.signedNonce, responseBase64: bodyText
        )
        guard let decryptedData = decrypted.data(using: .utf8),
              let parsedRaw = try? JSONSerialization.jsonObject(with: decryptedData) else {
            if bodyText.hasPrefix("<") || bodyText.lowercased().contains("login") {
                throw MiAuthError.expired("Mi cloud returned login/HTML body; session expired.")
            }
            throw MiAuthError.expired("Mi cloud decrypted response is not valid JSON; session expired.")
        }
        guard let parsed = parsedRaw as? [String: Any] else {
            throw MiAuthError.expired("Mi cloud decrypted response is not a JSON object; session expired.")
        }

        try MiDataClient.checkMiApiCode(parsed)
        return parsed
    }

    /// `checkMiApiCode` 等价逻辑：401/403/-1 或 message 含 auth/token/login/expired → expired，
    /// 其余非零 code → `MiAuthError.api`。
    static func checkMiApiCode(_ parsed: [String: Any]) throws {
        let code = jsonInt(parsed["code"]) ?? 0
        if code != 0 {
            let rawMsg = jsonString(parsed["message"]) ?? jsonString(parsed["msg"])
            let msg = rawMsg ?? "Mi error \(code)"
            if code == 401 || code == 403 || code == -1
                || msg.range(of: "auth|token|login|expired", options: [.regularExpression, .caseInsensitive]) != nil {
                throw MiAuthError.expired(msg)
            }
            throw MiAuthError.api(code: code, message: msg)
        }
    }

    private static let httpDateFormatters: [DateFormatter] = {
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy",
        ]
        return formats.map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = TimeZone(secondsFromGMT: 0)
            df.dateFormat = fmt
            return df
        }
    }()

    private static func parseRetryAfterMs(_ res: MiHttpResponse) -> Int? {
        let raw = res.headers["retry-after"] ?? res.headers.first { $0.key.lowercased() == "retry-after" }?.value
        guard let raStr = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raStr.isEmpty else {
            return nil
        }
        if let secs = Double(raStr), secs.isFinite, secs > 0 {
            return Int((secs * 1000).rounded())
        }
        for df in httpDateFormatters {
            if let date = df.date(from: raStr) {
                let ms = Int((date.timeIntervalSince1970 - Date().timeIntervalSince1970) * 1000)
                if ms > 0 { return ms }
                return nil
            }
        }
        return nil
    }

    // MARK: - 数据接口

    func fetchAllByTime(
        _ key: String,
        startSec: Int,
        endSec: Int,
        maxPages: Int = 80
    ) async throws -> [RawFitnessEntry] {
        var all: [RawFitnessEntry] = []
        var nextKey: String? = nil

        for _ in 0..<maxPages {
            var payload: [String: Any] = [
                "key": key,
                "start_time": startSec,
                "end_time": endSec,
                "reverse": true,
            ]
            if let nextKey = nextKey { payload["next_key"] = nextKey }

            let res = try await encryptedPost("/app/v1/data/get_fitness_data_by_time", payload: payload)
            let result = res["result"] as? [String: Any]
            let list = MiDataClient.jsonObjectArray(result?["data_list"])

            for item in list {
                guard let rawValue = item["value"], !(rawValue is NSNull),
                      let valueStr = MiDataClient.stringifyValue(rawValue) else { continue }
                all.append(RawFitnessEntry(
                    key: (item["key"] as? String) ?? key,
                    time: MiDataClient.jsonInt(item["time"]) ?? 0,
                    value: valueStr,
                    sid: item["sid"] as? String,
                    zoneOffset: MiDataClient.parseOptionalInt(item["zone_offset"])
                ))
            }

            let hasMore = MiDataClient.jsonBool(result?["has_more"]) ?? false
            let next = MiDataClient.jsonString(result?["next_key"])
            guard hasMore, let next = next, !next.isEmpty, next != nextKey else { break }
            nextKey = next
        }

        return all
    }

    /// 将多日大流量查询切成有界时间窗并发拉取（chunk 切分、重叠与整点对齐照搬参考实现）。
    func fetchAllByTimeChunked(
        _ key: String,
        startSec: Int,
        endSec: Int,
        chunkSec: Int,
        concurrency: Int = 4,
        overlapSec: Int = 0
    ) async throws -> [RawFitnessEntry] {
        let chunk = max(3600, chunkSec)
        let overlap = max(0, min(chunk / 2, max(0, overlapSec)))
        let conc = max(1, min(6, concurrency))
        let s = startSec
        let e = endSec
        if e - s <= chunk {
            return try await fetchAllByTime(key, startSec: s, endSec: e)
        }

        var chunks: [(Int, Int)] = []
        var cursor = e
        while cursor > s {
            var chunkStart = max(s, cursor - chunk - overlap)
            // 重叠 >= 1h 时把非首块起点向下对齐整点，避免服务端整点裁剪产生缝隙。
            if overlap >= 3600 && chunkStart > s {
                chunkStart = max(s, (chunkStart / 3600) * 3600)
            }
            chunks.append((chunkStart, cursor))
            if chunkStart <= s { break }
            cursor -= chunk
        }

        struct ChunkResult: Sendable {
            let index: Int
            let rows: [RawFitnessEntry]
        }
        var buckets = [[RawFitnessEntry]?](repeating: nil, count: chunks.count)
        try await withThrowingTaskGroup(of: ChunkResult.self) { group in
            var nextIdx = 0
            let initial = min(conc, chunks.count)
            for _ in 0..<initial {
                let idx = nextIdx
                nextIdx += 1
                let (cs, ce) = chunks[idx]
                group.addTask { [self] in
                    ChunkResult(index: idx, rows: try await self.fetchAllByTime(key, startSec: cs, endSec: ce))
                }
            }
            while let next = try await group.next() {
                buckets[next.index] = next.rows
                if nextIdx < chunks.count {
                    let j = nextIdx
                    nextIdx += 1
                    let (cs, ce) = chunks[j]
                    group.addTask { [self] in
                        ChunkResult(index: j, rows: try await self.fetchAllByTime(key, startSec: cs, endSec: ce))
                    }
                }
            }
        }
        return buckets.flatMap { $0 ?? [] }
    }

    func fetchLatest(_ keys: [String], limit: Int = 60) async throws -> [RawFitnessEntry] {
        let params: [[String: Any]] = keys.map { ["key": $0, "limit": limit] }
        let res = try await encryptedPost("/app/v1/data/get_latest_fitness_data", payload: ["params": params])

        let results: [[String: Any]]
        if let resultArr = res["result"] as? [[String: Any]] {
            results = resultArr
        } else if let resultObj = res["result"] as? [String: Any] {
            results = MiDataClient.jsonObjectArray(resultObj["data_list"])
        } else {
            results = []
        }

        var out: [RawFitnessEntry] = []
        for item in results {
            if item["data_list"] != nil {
                let subs = MiDataClient.jsonObjectArray(item["data_list"])
                for sub in subs {
                    guard let rawValue = sub["value"], !(rawValue is NSNull),
                          let valueStr = MiDataClient.stringifyValue(rawValue) else { continue }
                    let zOff = MiDataClient.parseOptionalInt(sub["zone_offset"])
                        ?? MiDataClient.parseOptionalInt(item["zone_offset"])
                    out.append(RawFitnessEntry(
                        key: (sub["key"] as? String) ?? (item["key"] as? String),
                        time: MiDataClient.jsonInt(sub["time"]) ?? 0,
                        value: valueStr,
                        sid: (sub["sid"] as? String) ?? (item["sid"] as? String),
                        zoneOffset: zOff
                    ))
                }
            } else if let value = item["value"], !(value is NSNull) {
                guard let valueStr = MiDataClient.stringifyValue(value) else { continue }
                out.append(RawFitnessEntry(
                    key: item["key"] as? String,
                    time: MiDataClient.jsonInt(item["time"]) ?? 0,
                    value: valueStr,
                    sid: item["sid"] as? String,
                    zoneOffset: MiDataClient.parseOptionalInt(item["zone_offset"])
                ))
            }
        }
        return out
    }

    func fetchSportRecords(
        _ startSec: Int,
        _ endSec: Int,
        maxPages: Int = 10
    ) async throws -> [RawSportRecord] {
        var all: [RawSportRecord] = []
        var nextKey: String? = nil

        for _ in 0..<maxPages {
            var payload: [String: Any] = [
                "start_time": startSec,
                "end_time": endSec,
                "limit": 50,
            ]
            if let nextKey = nextKey { payload["next_key"] = nextKey }

            let res = try await encryptedPost("/app/v1/data/get_sport_records_by_time", payload: payload)
            let result = res["result"] as? [String: Any]
            let list = MiDataClient.jsonObjectArray(result?["sport_records"])

            for item in list {
                guard let rawValue = item["value"], !(rawValue is NSNull),
                      let valueStr = MiDataClient.stringifyValue(rawValue) else { continue }
                all.append(RawSportRecord(
                    key: (item["key"] as? String) ?? "workout",
                    category: item["category"] as? String,
                    time: MiDataClient.jsonInt(item["time"]) ?? 0,
                    value: valueStr,
                    sid: item["sid"] as? String,
                    zoneOffset: MiDataClient.parseOptionalInt(item["zone_offset"])
                ))
            }

            let hasMore = MiDataClient.jsonBool(result?["has_more"]) ?? false
            let next = MiDataClient.jsonString(result?["next_key"])
            guard hasMore, let next = next, !next.isEmpty, next != nextKey else { break }
            nextKey = next
        }

        return all
    }

    /// 从 `/app/v1/source/get_source_list` 拉取并解析已绑定的主可穿戴型号。
    func fetchWearableModel() async throws -> String? {
        let res = try await encryptedPost("/app/v1/source/get_source_list", payload: ["page_size": 20])
        let result = res["result"] as? [String: Any]
        let list = MiDataClient.jsonObjectArray(result?["list"])
        return parsePrimaryWearableModel(list)
    }
}
