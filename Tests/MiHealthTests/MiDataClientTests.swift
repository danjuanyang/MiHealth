import Foundation
import XCTest
@testable import MiHealth

/// 数据面测试公共工具：表单解析、请求解密与加密响应构造。
enum MiDataTestSupport {
    static let ssecurity = MiCrypto.base64(Data("ssec-key-32-bytes-0123456789abcd".utf8))

    static func makeCredentials(
        region: String = "sg",
        passToken: String = "pt_1",
        serviceToken: String = "svc_1",
        cUserId: String? = "c_123"
    ) -> MiCredentials {
        MiCredentials(
            userId: "123", ssecurity: ssecurity, serviceToken: serviceToken,
            passToken: passToken, deviceId: "wb_1", region: region, cUserId: cUserId
        )
    }

    static func parseForm(_ body: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in body.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2 else { continue }
            let key = String(kv[0]).removingPercentEncoding ?? String(kv[0])
            let val = String(kv[1]).removingPercentEncoding ?? String(kv[1])
            out[key] = val
        }
        return out
    }

    static func signedNonce(for req: MiHttpRequest, ssecurity: String = MiDataTestSupport.ssecurity) -> String {
        let form = parseForm(req.body ?? "")
        return MiCrypto.computeSignedNonce(
            ssecurityBase64: ssecurity, nonceBase64: form["_nonce"] ?? ""
        )
    }

    static func decryptPayload(_ req: MiHttpRequest, ssecurity: String = MiDataTestSupport.ssecurity) -> [String: Any] {
        let form = parseForm(req.body ?? "")
        let nonce = form["_nonce"] ?? ""
        let signed = MiCrypto.computeSignedNonce(ssecurityBase64: ssecurity, nonceBase64: nonce)
        let plain = MiCrypto.decryptMiResponseText(
            signedNonce: signed, responseBase64: form["data"] ?? ""
        )
        guard let data = plain.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let obj = raw as? [String: Any] else {
            return [:]
        }
        return obj
    }

    static func encryptedResponse(
        signedNonce: String,
        json: [String: Any],
        status: Int = 200,
        headers: [String: String] = [:]
    ) -> MiHttpResponse {
        let plainData = (try? JSONSerialization.data(withJSONObject: json, options: [])) ?? Data("{}".utf8)
        let plaintext = String(decoding: plainData, as: UTF8.self)
        let cipher = MiCrypto.rc4Transform(signedNonceBase64: signedNonce, payload: Data(plaintext.utf8))
        return MiHttpResponse(
            status: status, ok: (200..<300).contains(status), headers: headers, setCookies: [],
            text: MiCrypto.base64(cipher), bytes: nil
        )
    }
}

/// 可线程安全地记录请求并按闭包脚本返回响应的 mock transport。
final class MiDataMockTransport: MiHttpTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (MiHttpRequest) throws -> MiHttpResponse
    private var recorded: [MiHttpRequest] = []

    init(handler: @escaping (MiHttpRequest) throws -> MiHttpResponse) {
        self.handler = handler
    }

    func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
        lock.lock()
        recorded.append(req)
        let h = handler
        lock.unlock()
        return try h(req)
    }

    var requests: [MiHttpRequest] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func setHandler(_ h: @escaping (MiHttpRequest) throws -> MiHttpResponse) {
        lock.lock()
        handler = h
        lock.unlock()
    }
}

final class MiDataClientTests: XCTestCase {
    private let ssecurity = MiDataTestSupport.ssecurity

    private func makeClient(
        transport: MiHttpTransport, timeoutMs: Int = 30_000, region: String = "sg"
    ) -> MiDataClient {
        MiDataClient(
            credentials: MiDataTestSupport.makeCredentials(region: region),
            transport: transport,
            timeoutMs: timeoutMs
        )
    }

    // MARK: 表单构造与响应解密

    func test_encryptedPost_builds_form_and_decrypts() async throws {
        let transport = MiDataMockTransport { req in
            let form = MiDataTestSupport.parseForm(req.body ?? "")
            XCTAssertNotNil(form["_nonce"])
            XCTAssertNotNil(form["data"])
            XCTAssertNotNil(form["rc4_hash__"])
            XCTAssertNotNil(form["signature"])
            XCTAssertEqual(form.count, 4)

            // 校验请求头与传输选项。
            XCTAssertEqual(req.url, "https://sg.hlth.io.mi.com/app/v1/data/get_latest_fitness_data")
            XCTAssertEqual(req.method, "POST")
            XCTAssertEqual(req.headers["Content-Type"], "application/x-www-form-urlencoded")
            XCTAssertEqual(req.headers["User-Agent"], PassportAuth.dataUserAgent)
            let cookie = req.headers["Cookie"] ?? ""
            XCTAssertTrue(cookie.contains("serviceToken=svc_1"))
            XCTAssertTrue(cookie.contains("cUserId=c_123"))
            XCTAssertTrue(cookie.contains("PassportDeviceId=wb_1"))
            XCTAssertTrue(cookie.contains("locale=en"))
            XCTAssertTrue(cookie.contains("auth_key=rwelJuWBFJxmbMKD"))
            XCTAssertFalse(cookie.contains("userId=123"))
            XCTAssertEqual(req.redirect, .follow)
            XCTAssertEqual(req.responseType, .text)
            XCTAssertEqual(req.timeoutMs, 30_000)

            // 用 ssecurity + nonce 解密请求 payload。
            let payload = MiDataTestSupport.decryptPayload(req)
            XCTAssertEqual(payload["key"] as? String, "heart_rate")
            XCTAssertEqual(payload["reverse"] as? Bool, true)

            let signed = MiDataTestSupport.signedNonce(for: req)
            return MiDataTestSupport.encryptedResponse(
                signedNonce: signed,
                json: ["code": 0, "result": ["ok": true, "n": 7] as [String: Any]]
            )
        }

        let client = makeClient(transport: transport)
        let res = try await client.encryptedPost(
            "/app/v1/data/get_latest_fitness_data",
            payload: ["key": "heart_rate", "reverse": true]
        )
        XCTAssertEqual(res["code"] as? Int, 0)
        let result = try XCTUnwrap(res["result"] as? [String: Any])
        XCTAssertEqual(result["ok"] as? Bool, true)
        XCTAssertEqual(result["n"] as? Int, 7)
        XCTAssertEqual(transport.requests.count, 1)
    }

    // MARK: HTTP 401 → expired

    func test_401_throws_expired() async throws {
        let transport = MiDataMockTransport { _ in
            MiHttpResponse(status: 401, ok: false, headers: [:], setCookies: [], text: "unauthorized")
        }
        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchAllByTime("heart_rate", startSec: 1000, endSec: 2000)
            XCTFail("expected MiAuthError.expired")
        } catch let error as MiAuthError {
            guard case .expired(let msg) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(msg.contains("401"))
        }
        // expired 不重试。
        XCTAssertEqual(transport.requests.count, 1)
    }

    // MARK: 可重试 HTTP 错误（503 两次后成功）

    func test_http_error_retryable() async throws {
        let counter = RequestLog()
        let transport = MiDataMockTransport { req in
            counter.append("hit")
            let count = counter.snapshot().count
            if count <= 2 {
                return MiHttpResponse(
                    status: 503, ok: false, headers: [:], setCookies: [], text: "Service Unavailable"
                )
            }
            let signed = MiDataTestSupport.signedNonce(for: req)
            return MiDataTestSupport.encryptedResponse(
                signedNonce: signed,
                json: ["code": 0, "result": ["data_list": [] as [Any], "has_more": false] as [String: Any]]
            )
        }
        let client = makeClient(transport: transport)
        let rows = try await client.fetchAllByTime("heart_rate", startSec: 1000, endSec: 2000)
        XCTAssertTrue(rows.isEmpty)
        XCTAssertEqual(counter.snapshot().count, 3)
        // 验证 503 错误消息带 Transient 前缀（使 isRetryableNetworkError 命中）。
        let transient = MiRetryableError(message: "Transient Mi cloud HTTP 503: busy")
        XCTAssertTrue(MiDataClient.isRetryableNetworkError(transient))
    }

    func test_non_2xx_nonTransient_not_retryable() async throws {
        let transport = MiDataMockTransport { _ in
            MiHttpResponse(status: 400, ok: false, headers: [:], setCookies: [], text: "bad request")
        }
        let client = makeClient(transport: transport)
        do {
            _ = try await client.fetchAllByTime("heart_rate", startSec: 1000, endSec: 2000)
            XCTFail("expected error")
        } catch {
            let message = MiDataClient.errorMessage(error)
            XCTAssertEqual(message, "Mi cloud HTTP 400: bad request")
        }
        XCTAssertEqual(transport.requests.count, 1)
    }

    func test_429_parses_retry_after() async throws {
        let transport = MiDataMockTransport { _ in
            MiHttpResponse(
                status: 429, ok: false, headers: ["retry-after": "2"], setCookies: [], text: "slow down"
            )
        }
        let client = makeClient(transport: transport, timeoutMs: 4_000)
        do {
            _ = try await client.fetchAllByTime("heart_rate", startSec: 1000, endSec: 2000)
            XCTFail("expected error")
        } catch let error as MiRetryableError {
            XCTAssertTrue(error.message.hasPrefix("Transient Mi cloud HTTP 429"))
            XCTAssertEqual(error.retryAfterMs, 2_000)
        }
    }

    // MARK: 共享闸门并发上限（actor RequestGate 无死锁、槽位可回收）

    func test_requestGate_limitsConcurrency_andReleases() async {
        let gate = RequestGate(maxConcurrent: 2)
        let events = RequestLog()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await gate.acquire()
                    events.append("+")
                    try? await Task<Never, Never>.sleep(nanoseconds: 5_000_000)
                    events.append("-")
                    await gate.release()
                }
            }
        }
        let log = events.snapshot()
        var running = 0
        var maxRunning = 0
        for event in log {
            if event == "+" { running += 1 } else { running -= 1 }
            if running > maxRunning { maxRunning = running }
        }
        XCTAssertEqual(log.count, 16)
        XCTAssertLessThanOrEqual(maxRunning, 2)
        XCTAssertEqual(running, 0)
    }

    // MARK: 空 body 可重试

    func test_emptyBody_retryable() async throws {
        let attempts = RequestLog()
        let transport = MiDataMockTransport { _ in
            attempts.append("hit")
            return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "  ")
        }
        // timeoutMs <= 5000 时 maxAttempts = 1，避免等待退避。
        let client = makeClient(transport: transport, timeoutMs: 4_000)
        do {
            _ = try await client.fetchAllByTime("heart_rate", startSec: 1000, endSec: 2000)
            XCTFail("expected retryable error")
        } catch {
            XCTAssertFalse(error is MiAuthError, "empty body must not be MiAuthError")
            let message = MiDataClient.errorMessage(error)
            XCTAssertTrue(message.contains("empty response"), "unexpected message: \(message)")
            XCTAssertTrue(MiDataClient.isRetryableNetworkError(error))
        }
        XCTAssertEqual(attempts.snapshot().count, 1)
    }

    // MARK: HTTP 200 明文 JSON 错误

    func test_plainJsonError_authExpired() async throws {
        let transport = MiDataMockTransport { _ in
            MiHttpResponse(
                status: 200, ok: true, headers: [:], setCookies: [],
                text: "{\"code\":401,\"message\":\"invalid serviceToken\"}"
            )
        }
        let client = makeClient(transport: transport, timeoutMs: 4_000)
        do {
            _ = try await client.fetchAllByTime("heart_rate", startSec: 1000, endSec: 2000)
            XCTFail("expected MiAuthError.expired")
        } catch let error as MiAuthError {
            guard case .expired(let msg) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertEqual(msg, "invalid serviceToken")
        }
        XCTAssertEqual(transport.requests.count, 1)
    }

    func test_plainJsonNonAuthError_isApiError() async throws {
        let transport = MiDataMockTransport { _ in
            MiHttpResponse(
                status: 200, ok: true, headers: [:], setCookies: [],
                text: "{\"code\":10001,\"message\":\"bad parameter\"}"
            )
        }
        let client = makeClient(transport: transport, timeoutMs: 4_000)
        do {
            _ = try await client.fetchAllByTime("heart_rate", startSec: 1000, endSec: 2000)
            XCTFail("expected MiAuthError.api")
        } catch let error as MiAuthError {
            guard case .api(let code, let message) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertEqual(code, 10001)
            XCTAssertEqual(message, "bad parameter")
        }
        XCTAssertFalse(MiDataClient.isRetryableNetworkError(MiAuthError.api(code: 10001, message: "x")))
    }

    // MARK: 分页

    func test_fetchAllByTime_pagination() async throws {
        let transport = MiDataMockTransport { req in
            let payload = MiDataTestSupport.decryptPayload(req)
            let signed = MiDataTestSupport.signedNonce(for: req)
            let nextKey = payload["next_key"] as? String
            if nextKey == nil {
                return MiDataTestSupport.encryptedResponse(
                    signedNonce: signed,
                    json: [
                        "code": 0,
                        "result": [
                            "data_list": [
                                ["key": "heart_rate", "time": 1000,
                                 "value": "{\"bpm\":70,\"time\":1000}", "sid": "s1", "zone_offset": 28800] as [String: Any],
                                ["key": "heart_rate", "time": 1060,
                                 "value": ["bpm", 72] as [Any]] as [String: Any],
                            ] as [[String: Any]],
                            "has_more": true,
                            "next_key": "k2",
                        ] as [String: Any],
                    ]
                )
            }
            return MiDataTestSupport.encryptedResponse(
                signedNonce: signed,
                json: [
                    "code": 0,
                    "result": [
                        "data_list": [
                            ["time": 1120, "value": "{\"bpm\":75,\"time\":1120}"] as [String: Any],
                        ] as [[String: Any]],
                        // next_key 与上一页相同 → 终止，避免死循环。
                        "has_more": true,
                        "next_key": "k2",
                    ] as [String: Any],
                ]
            )
        }
        let client = makeClient(transport: transport)
        let rows = try await client.fetchAllByTime("heart_rate", startSec: 900, endSec: 2000)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].key, "heart_rate")
        XCTAssertEqual(rows[0].time, 1000)
        XCTAssertEqual(rows[0].value, "{\"bpm\":70,\"time\":1000}")
        XCTAssertEqual(rows[0].sid, "s1")
        XCTAssertEqual(rows[0].zoneOffset, 28800)
        // 非字符串 value 序列化为 JSON 字符串。
        XCTAssertTrue(rows[1].value.contains("\"bpm\""))
        // 缺省 key 回退请求的 key。
        XCTAssertEqual(rows[2].key, "heart_rate")
        XCTAssertEqual(rows[2].time, 1120)

        // 校验两页 payload：第一页无 next_key，第二页携带 next_key。
        XCTAssertEqual(transport.requests.count, 2)
        let p1 = MiDataTestSupport.decryptPayload(transport.requests[0])
        XCTAssertNil(p1["next_key"])
        XCTAssertEqual(p1["key"] as? String, "heart_rate")
        XCTAssertEqual(p1["start_time"] as? Int, 900)
        XCTAssertEqual(p1["end_time"] as? Int, 2000)
        XCTAssertEqual(p1["reverse"] as? Bool, true)
        let p2 = MiDataTestSupport.decryptPayload(transport.requests[1])
        XCTAssertEqual(p2["next_key"] as? String, "k2")
    }

    // MARK: fetchLatest

    func test_fetchLatest_nested_data_list() async throws {
        let transport = MiDataMockTransport { req in
            let payload = MiDataTestSupport.decryptPayload(req)
            let params = payload["params"] as? [[String: Any]] ?? []
            XCTAssertEqual(params.count, 1)
            XCTAssertEqual(params[0]["key"] as? String, "resting_heart_rate")
            XCTAssertEqual(params[0]["limit"] as? Int, 60)

            let signed = MiDataTestSupport.signedNonce(for: req)
            return MiDataTestSupport.encryptedResponse(
                signedNonce: signed,
                json: [
                    "code": 0,
                    "result": [
                        "data_list": [
                            [
                                "key": "resting_heart_rate",
                                "zone_offset": 32400,
                                "data_list": [
                                    ["time": 2000, "value": "{\"bpm\":55,\"time\":2000}"] as [String: Any],
                                    ["time": 2100, "value": ["nested", true] as [Any], "zone_offset": 28800] as [String: Any],
                                ] as [[String: Any]],
                            ] as [String: Any],
                            [
                                "key": "steps",
                                "time": 3000,
                                "value": "{\"steps\":120}",
                                "sid": "s9",
                            ] as [String: Any],
                        ] as [[String: Any]],
                    ] as [String: Any],
                ]
            )
        }
        let client = makeClient(transport: transport)
        let rows = try await client.fetchLatest(["resting_heart_rate"], limit: 60)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].key, "resting_heart_rate")
        XCTAssertEqual(rows[0].time, 2000)
        XCTAssertEqual(rows[0].zoneOffset, 32400)
        XCTAssertEqual(rows[1].time, 2100)
        XCTAssertEqual(rows[1].zoneOffset, 28800)
        XCTAssertTrue(rows[1].value.contains("\"nested\""))
        XCTAssertEqual(rows[2].key, "steps")
        XCTAssertEqual(rows[2].sid, "s9")
    }

    // MARK: 分块与重叠

    func test_chunked_splits_and_overlaps() async throws {
        let ssecurity = self.ssecurity
        let transport = MiDataMockTransport { req in
            let payload = MiDataTestSupport.decryptPayload(req, ssecurity: ssecurity)
            let signed = MiDataTestSupport.signedNonce(for: req, ssecurity: ssecurity)
            let start = payload["start_time"] as? Int ?? 0
            return MiDataTestSupport.encryptedResponse(
                signedNonce: signed,
                json: [
                    "code": 0,
                    "result": [
                        "data_list": [
                            ["key": "heart_rate", "time": start + 60, "value": "{\"bpm\":72}"] as [String: Any],
                        ] as [[String: Any]],
                        "has_more": false,
                    ] as [String: Any],
                ]
            )
        }
        let client = MiDataClient(credentials: MiDataTestSupport.makeCredentials(), transport: transport)
        let end = 1_765_240_000
        let start = end - 3 * 86_400

        // 1. 无重叠：3 天按 1 天切分 → 3 块，合并 3 行。
        let rows = try await client.fetchAllByTimeChunked(
            "heart_rate", startSec: start, endSec: end,
            chunkSec: 86_400, concurrency: 2, overlapSec: 0
        )
        XCTAssertEqual(rows.count, 3)
        let ranges = transport.requests.map { req -> (Int, Int) in
            let p = MiDataTestSupport.decryptPayload(req, ssecurity: ssecurity)
            return (p["start_time"] as? Int ?? 0, p["end_time"] as? Int ?? 0)
        }.sorted { $0.0 < $1.0 }
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ranges[0].0, start)
        XCTAssertEqual(ranges[2].1, end)
        for r in ranges {
            XCTAssertEqual(r.1 - r.0, 86_400)
        }

        // 2. 跨度 <= chunkSec：不切分，直接单请求（即使给了 overlapSec，单次并发生效）。
        let smallStart = end - 3600
        let small = try await client.fetchAllByTimeChunked(
            "heart_rate", startSec: smallStart, endSec: end,
            chunkSec: 86_400, concurrency: 2, overlapSec: 7200
        )
        XCTAssertEqual(small.count, 1)
        XCTAssertEqual(transport.requests.count, 4)
        let lastPayload = MiDataTestSupport.decryptPayload(transport.requests.last!, ssecurity: ssecurity)
        XCTAssertEqual(lastPayload["start_time"] as? Int, smallStart)
        XCTAssertEqual(lastPayload["end_time"] as? Int, end)
    }

    func test_chunked_aligns_overlap_to_hour() async throws {
        let ssecurity = self.ssecurity
        let transport = MiDataMockTransport { req in
            let signed = MiDataTestSupport.signedNonce(for: req, ssecurity: ssecurity)
            return MiDataTestSupport.encryptedResponse(
                signedNonce: signed,
                json: ["code": 0, "result": ["data_list": [] as [Any], "has_more": false] as [String: Any]]
            )
        }
        let client = MiDataClient(credentials: MiDataTestSupport.makeCredentials(), transport: transport)
        // 6 天跨度、24h 块、2h 重叠、起点带 ~3.5h 非整点偏移：
        // 第 2 块原始起点 `e - 86400 - 86400 - 7200` 非整点，对齐后应向下取整到整点。
        let end = 1_765_240_000
        let start = end - 6 * 86_400 + 12_600
        _ = try await client.fetchAllByTimeChunked(
            "heart_rate", startSec: start, endSec: end,
            chunkSec: 86_400, concurrency: 2, overlapSec: 7200
        )
        let starts = transport.requests.map { req -> Int in
            let p = MiDataTestSupport.decryptPayload(req, ssecurity: ssecurity)
            return p["start_time"] as? Int ?? 0
        }
        XCTAssertEqual(starts.count, 6)
        XCTAssertTrue(starts.contains(start))
        let expectedAligned = ((end - 2 * 86_400 - 7200) / 3600) * 3600
        XCTAssertTrue(starts.contains(expectedAligned), "missing hour-aligned chunk start \(expectedAligned): \(starts)")
        // 相邻块起点递减，非首块起点全部对齐到整点，末块起点为请求起点。
        let sortedStarts = starts.sorted(by: >)
        XCTAssertEqual(sortedStarts.last, start)
        for i in 0..<(sortedStarts.count - 1) {
            let diff = sortedStarts[i] - sortedStarts[i + 1]
            XCTAssertGreaterThan(diff, 0)
            XCTAssertLessThanOrEqual(diff, 86_400 + 7200 + 3600)
        }
        for s in sortedStarts where s != start {
            XCTAssertEqual(s % 3600, 0, "chunk start \(s) not hour aligned")
        }
    }

    // MARK: 运动记录与设备型号

    func test_fetchSportRecords_and_wearableModel() async throws {
        let transport = MiDataMockTransport { req in
            let signed = MiDataTestSupport.signedNonce(for: req)
            if req.url.contains("get_sport_records_by_time") {
                let payload = MiDataTestSupport.decryptPayload(req)
                XCTAssertEqual(payload["limit"] as? Int, 50)
                return MiDataTestSupport.encryptedResponse(
                    signedNonce: signed,
                    json: [
                        "code": 0,
                        "result": [
                            "sport_records": [
                                ["time": 1500, "value": "{\"duration\":600}", "category": "run"] as [String: Any],
                            ] as [[String: Any]],
                            "has_more": false,
                        ] as [String: Any],
                    ]
                )
            }
            if req.url.contains("get_source_list") {
                let payload = MiDataTestSupport.decryptPayload(req)
                XCTAssertEqual(payload["page_size"] as? Int, 20)
                XCTAssertEqual(req.url, "https://sg.hlth.io.mi.com/app/v1/source/get_source_list")
                return MiDataTestSupport.encryptedResponse(
                    signedNonce: signed,
                    json: [
                        "code": 0,
                        "result": [
                            "list": [
                                ["model": "miwear.watch.q66gln", "status": 1, "update_time": 100] as [String: Any],
                            ] as [[String: Any]],
                        ] as [String: Any],
                    ]
                )
            }
            return MiDataHttpStub.notFound()
        }
        let client = makeClient(transport: transport)
        let sports = try await client.fetchSportRecords(1000, 2000)
        XCTAssertEqual(sports.count, 1)
        XCTAssertEqual(sports[0].key, "workout")
        XCTAssertEqual(sports[0].category, "run")
        XCTAssertEqual(sports[0].time, 1500)

        let model = try await client.fetchWearableModel()
        XCTAssertEqual(model, "miwear.watch.q66gln")
    }

    func test_retryable_error_classification() {
        XCTAssertFalse(MiDataClient.isRetryableNetworkError(MiAuthError.expired("x")))
        XCTAssertFalse(MiDataClient.isRetryableNetworkError(MiAuthError.api(code: 5, message: "auth token")))
        XCTAssertFalse(MiDataClient.isRetryableNetworkError(MiAuthError.cancelled))
        XCTAssertTrue(MiDataClient.isRetryableNetworkError(MiAuthError.network("[timeout] timed out")))
        XCTAssertTrue(MiDataClient.isRetryableNetworkError(
            MiRetryableError(message: "Transient Mi cloud HTTP 503: busy")
        ))
        XCTAssertFalse(MiDataClient.isRetryableNetworkError(
            MiRetryableError(message: "Mi cloud HTTP 404: gone")
        ))
        XCTAssertFalse(MiDataClient.isRetryableNetworkError(
            MiRetryableError(message: "Mi API error (50001): bad")
        ))
    }
}

enum MiDataHttpStub {
    static func notFound() -> MiHttpResponse {
        MiHttpResponse(status: 404, ok: false, headers: [:], setCookies: [], text: "not found")
    }
}
