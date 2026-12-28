import Foundation
import XCTest
@testable import MiHealth

final class PullAutoRefreshTests: XCTestCase {
    private let baseSSecurity = MiDataTestSupport.ssecurity
    private let refreshedSSecurity = MiCrypto.base64(Data("ssec-new-32-bytes-0123456789abcd".utf8))

    private func makeCreds(
        region: String = "sg",
        passToken: String = "pt_1",
        serviceToken: String = "svc_1"
    ) -> MiCredentials {
        MiCredentials(
            userId: "123", ssecurity: baseSSecurity, serviceToken: serviceToken,
            passToken: passToken, deviceId: "wb_1", region: region, cUserId: "c_123"
        )
    }

    private func host(_ req: MiHttpRequest) -> String {
        URL(string: req.url)?.host ?? ""
    }

    private func path(_ req: MiHttpRequest) -> String {
        URL(string: req.url)?.path ?? ""
    }

    /// 请求证书系列时，从候选中找出加密请求 body 所用的 ssecurity，得到对应 signedNonce。
    private func resolveSignedNonce(_ req: MiHttpRequest, _ candidates: [String]) -> String {
        let form = MiDataTestSupport.parseForm(req.body ?? "")
        let nonce = form["_nonce"] ?? ""
        let data = form["data"] ?? ""
        for ssec in candidates {
            let signed = MiCrypto.computeSignedNonce(ssecurityBase64: ssec, nonceBase64: nonce)
            let plain = MiCrypto.decryptMiResponseText(signedNonce: signed, responseBase64: data)
            if plain.hasPrefix("{") { return signed }
        }
        return MiCrypto.computeSignedNonce(ssecurityBase64: candidates[0], nonceBase64: nonce)
    }

    private func jsonResponse(_ obj: [String: Any], status: Int = 200, setCookies: [String] = []) -> MiHttpResponse {
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [])
        let json = String(decoding: data, as: UTF8.self)
        return MiHttpResponse(
            status: status, ok: (200..<300).contains(status), headers: [:],
            setCookies: setCookies, text: "\(XIAOMI_JSON_PREFIX)\(json)"
        )
    }

    private func httpError(_ status: Int, _ body: String) -> MiHttpResponse {
        MiHttpResponse(status: status, ok: false, headers: [:], setCookies: [], text: body)
    }

    /// 按端点路径返回加密空结果。
    private func encryptedEmpty(_ req: MiHttpRequest, _ signed: String) -> MiHttpResponse {
        let result: [String: Any]
        switch path(req) {
        case "/app/v1/data/get_fitness_data_by_time":
            result = ["data_list": [] as [Any], "has_more": false]
        case "/app/v1/data/get_sport_records_by_time":
            result = ["sport_records": [] as [Any], "has_more": false]
        case "/app/v1/source/get_source_list":
            result = ["list": [] as [Any]]
        default:
            result = ["data_list": [] as [Any]]
        }
        return MiDataTestSupport.encryptedResponse(
            signedNonce: signed, json: ["code": 0, "result": result]
        )
    }

    // MARK: 1. 401 → refreshSession → 重试成功

    func test_refresh_on_401() async throws {
        let refreshedFlag = RequestLog()
        let callbackCreds = RequestLog()
        let candidates = [baseSSecurity, refreshedSSecurity]
        let transport = MiDataMockTransport { [self] req in
            let h = self.host(req)
            let isDataHost = h.hasSuffix("hlth.io.mi.com") && h != "sts-hlth.io.mi.com"
            if h == "account.xiaomi.com" {
                return self.jsonResponse([
                    "code": 0,
                    "userId": "123",
                    "cUserId": "c_123",
                    "ssecurity": self.refreshedSSecurity,
                    "passToken": "pt_rotated",
                    "location": "https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Singapore",
                ])
            }
            if h == "sts-hlth.io.mi.com" {
                refreshedFlag.append("refreshed")
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=svc_new; Domain=.hlth.io.mi.com"], text: "ok"
                )
            }
            guard isDataHost else {
                return self.httpError(404, "unexpected host \(h)")
            }
            // 刷新前的一批数据请求全部 401。
            if refreshedFlag.snapshot().isEmpty {
                return self.httpError(401, "unauthorized")
            }
            let cookie = req.headers["Cookie"] ?? ""
            if cookie.contains("serviceToken=svc_new") {
                let signed = self.resolveSignedNonce(req, [self.refreshedSSecurity])
                return self.encryptedEmpty(req, signed)
            }
            let signed = self.resolveSignedNonce(req, candidates)
            return self.encryptedEmpty(req, signed)
        }

        do {
            let result = try await MiSyncEngine.pullMiFitnessWithAutoRefresh(
                creds: makeCreds(), days: 7, timeZone: "Asia/Taipei", transport: transport,
                options: PullSyncOptions(onCredentialsRefreshed: { creds in
                    callbackCreds.append(creds.serviceToken)
                })
            )
            XCTAssertTrue(result.credentialsUpdated)
            XCTAssertEqual(result.credentials.serviceToken, "svc_new")
            XCTAssertEqual(result.credentials.ssecurity, refreshedSSecurity)
            XCTAssertEqual(result.credentials.passToken, "pt_rotated")
            XCTAssertEqual(result.credentials.region, "sg")
            XCTAssertEqual(result.batch.heartRate.count, 0)
            XCTAssertEqual(callbackCreds.snapshot(), ["svc_new"])
            // 刷新后的重试批次确实带新 serviceToken 发向了 sg shard。
            let afterRefresh = transport.requests.filter { req in
                (req.headers["Cookie"] ?? "").contains("serviceToken=svc_new")
            }
            XCTAssertFalse(afterRefresh.isEmpty)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: 2. 全量零记录 → 探测区域并切换重试

    func test_full_sync_zero_records_probes_regions() async throws {
        let nowSec = Int(Date().timeIntervalSince1970)
        let callbackRegions = RequestLog()
        let candidates = [baseSSecurity]
        let transport = MiDataMockTransport { [self] req in
            let h = self.host(req)
            let signed = self.resolveSignedNonce(req, candidates)
            let payload = MiDataTestSupport.decryptPayload(req)
            if h == "sg.hlth.io.mi.com" {
                if self.path(req) == "/app/v1/data/get_latest_fitness_data" {
                    let params = payload["params"] as? [[String: Any]] ?? []
                    let limit = params.first?["limit"] as? Int ?? 0
                    if limit == 3 {
                        // 区域探测：sg shard 有新鲜数据。
                        return MiDataTestSupport.encryptedResponse(
                            signedNonce: signed,
                            json: [
                                "code": 0,
                                "result": ["data_list": [
                                    ["key": "sleep", "time": nowSec - 60, "value": "{}"] as [String: Any],
                                ] as [[String: Any]]] as [String: Any],
                            ]
                        )
                    }
                    return self.encryptedEmpty(req, signed)
                }
                if self.path(req) == "/app/v1/data/get_fitness_data_by_time",
                   payload["key"] as? String == "heart_rate" {
                    let t = nowSec - 120
                    return MiDataTestSupport.encryptedResponse(
                        signedNonce: signed,
                        json: [
                            "code": 0,
                            "result": [
                                "data_list": [
                                    ["key": "heart_rate", "time": t,
                                     "value": "{\"bpm\":68,\"time\":\(t)}"] as [String: Any],
                                ] as [[String: Any]],
                                "has_more": false,
                            ] as [String: Any],
                        ]
                    )
                }
                return self.encryptedEmpty(req, signed)
            }
            return self.encryptedEmpty(req, signed)
        }

        do {
            let result = try await MiSyncEngine.pullMiFitnessWithAutoRefresh(
                creds: makeCreds(region: "cn"), days: 7, timeZone: "Asia/Taipei",
                transport: transport,
                options: PullSyncOptions(onCredentialsRefreshed: { creds in
                    callbackRegions.append(creds.region)
                })
            )
            XCTAssertEqual(result.credentials.region, "sg")
            XCTAssertTrue(result.credentialsUpdated)
            XCTAssertEqual(result.batch.heartRate.count, 1)
            XCTAssertEqual(result.batch.heartRate.first?.bpm, 68)
            XCTAssertEqual(callbackRegions.snapshot(), ["sg"])
            // 探测覆盖了 cn 与其他 shard。
            let hosts = Set(transport.requests.compactMap { URL(string: $0.url)?.host })
            XCTAssertTrue(hosts.contains("hlth.io.mi.com"))
            XCTAssertTrue(hosts.contains("sg.hlth.io.mi.com"))
            XCTAssertTrue(hosts.contains("us.hlth.io.mi.com"))
            // 最终数据请求发向 sg。
            let sgDataReqs = transport.requests.filter {
                URL(string: $0.url)?.host == "sg.hlth.io.mi.com"
                    && self.path($0) == "/app/v1/data/get_fitness_data_by_time"
            }
            XCTAssertFalse(sgDataReqs.isEmpty)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: 3. 非 critical 失败记录到 failedStreams（不含 device_model）

    func test_partial_noncritical_failure_recorded() async throws {
        let candidates = [baseSSecurity]
        let transport = MiDataMockTransport { [self] req in
            let signed = self.resolveSignedNonce(req, candidates)
            let payload = MiDataTestSupport.decryptPayload(req)
            if self.path(req) == "/app/v1/data/get_fitness_data_by_time",
               payload["key"] as? String == "spo2" {
                return self.httpError(400, "bad spo2")
            }
            if self.path(req) == "/app/v1/source/get_source_list" {
                return self.httpError(400, "bad source")
            }
            return self.encryptedEmpty(req, signed)
        }

        let batch = try await MiSyncEngine.pullMiFitnessBatch(
            creds: makeCreds(), days: 2, timeZone: "Asia/Taipei", transport: transport
        )
        XCTAssertEqual(batch.failedStreams, [
            FailedStream(name: "spo2", error: "Mi cloud HTTP 400: bad spo2"),
        ])
        XCTAssertNil(batch.deviceModel)
        XCTAssertTrue(batch.heartRate.isEmpty)
        XCTAssertTrue(batch.sleep.isEmpty)
        XCTAssertTrue(batch.steps.isEmpty)
        XCTAssertTrue(batch.calories.isEmpty)
    }

    // MARK: 4. critical 失败聚合抛错

    func test_critical_failure_throws() async throws {
        let candidates = [baseSSecurity]
        let transport = MiDataMockTransport { [self] req in
            let signed = self.resolveSignedNonce(req, candidates)
            let payload = MiDataTestSupport.decryptPayload(req)
            if self.path(req) == "/app/v1/data/get_fitness_data_by_time" {
                switch payload["key"] as? String {
                case "heart_rate":
                    return self.httpError(400, "hr down")
                case "sleep":
                    return self.httpError(400, "sleep down")
                default:
                    break
                }
            }
            return self.encryptedEmpty(req, signed)
        }

        do {
            _ = try await MiSyncEngine.pullMiFitnessBatch(
                creds: makeCreds(), days: 1, timeZone: "Asia/Taipei", transport: transport
            )
            XCTFail("expected critical failure")
        } catch {
            let message = (error as? MiSyncError)?.message ?? MiDataClient.errorMessage(error)
            XCTAssertTrue(
                message.hasPrefix("Mi Fitness sync failed on heart_rate, sleep: "),
                "unexpected message: \(message)"
            )
            XCTAssertTrue(message.contains("Mi cloud HTTP 400: hr down"), "unexpected message: \(message)")
        }
    }

    func test_expired_propagates_as_auth_error() async throws {
        let candidates = [baseSSecurity]
        let transport = MiDataMockTransport { [self] req in
            let signed = self.resolveSignedNonce(req, candidates)
            let payload = MiDataTestSupport.decryptPayload(req)
            if self.path(req) == "/app/v1/data/get_fitness_data_by_time",
               payload["key"] as? String == "sleep" {
                return self.httpError(401, "expired")
            }
            return self.encryptedEmpty(req, signed)
        }

        do {
            _ = try await MiSyncEngine.pullMiFitnessBatch(
                creds: makeCreds(), days: 1, timeZone: "Asia/Taipei", transport: transport
            )
            XCTFail("expected MiAuthError.expired")
        } catch let error as MiAuthError {
            guard case .expired = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }

    // MARK: 5. 增量窗口收窄

    func test_incremental_window_clamps() async throws {
        let candidates = [baseSSecurity]
        let nowBefore = Int(Date().timeIntervalSince1970)
        let since = nowBefore - 1800
        let tz = "Asia/Taipei"

        let transport = MiDataMockTransport { [self] req in
            let signed = self.resolveSignedNonce(req, candidates)
            return self.encryptedEmpty(req, signed)
        }

        let batch = try await MiSyncEngine.pullMiFitnessBatch(
            creds: makeCreds(), days: 7, timeZone: tz, transport: transport,
            transportOptions: PullSyncOptions(
                sinceSec: since, lastHrDataSec: nil, knownDeviceModel: "miwear.watch.q66gln"
            )
        )
        // 增量同步且有已知型号：跳过 get_source_list 并回填已知型号。
        XCTAssertFalse(transport.requests.contains { self.path($0) == "/app/v1/source/get_source_list" })
        XCTAssertEqual(batch.deviceModel, "miwear.watch.q66gln")

        var ranges: [(key: String, start: Int, end: Int)] = []
        for req in transport.requests {
            let payload = MiDataTestSupport.decryptPayload(req)
            if path(req) == "/app/v1/data/get_fitness_data_by_time" {
                XCTAssertEqual(payload["reverse"] as? Bool, true)
                guard let key = payload["key"] as? String,
                      let start = payload["start_time"] as? Int,
                      let end = payload["end_time"] as? Int else { continue }
                ranges.append((key, start, end))
            } else if path(req) == "/app/v1/data/get_sport_records_by_time" {
                guard let start = payload["start_time"] as? Int,
                      let end = payload["end_time"] as? Int else { continue }
                ranges.append(("sport_records", start, end))
            }
        }

        let nowAfter = Int(Date().timeIntervalSince1970)

        // heart_rate：since - 6h 起步，单次请求覆盖约 6.5h（< 8h，不切块）。
        let hrRanges = ranges.filter { $0.key == "heart_rate" }
        XCTAssertEqual(hrRanges.count, 1)
        XCTAssertEqual(hrRanges[0].start, since - 6 * 3600)
        XCTAssertLessThanOrEqual(hrRanges[0].end, nowAfter + 5)
        XCTAssertGreaterThanOrEqual(hrRanges[0].end, nowBefore - 5)
        let hrSpan = hrRanges[0].end - hrRanges[0].start
        XCTAssertGreaterThanOrEqual(hrSpan, 6 * 3600 + 1800 - 5)
        XCTAssertLessThan(hrSpan, 8 * 3600)

        // sleep：低频流至少保留 48h 窗口（now - 48h）。
        let sleepRanges = ranges.filter { $0.key == "sleep" }
        XCTAssertEqual(sleepRanges.count, 1)
        let sleepStart = sleepRanges[0].start
        XCTAssertLessThanOrEqual(abs(sleepStart - (nowBefore - 2 * 86_400)), 5)
        XCTAssertGreaterThanOrEqual(sleepRanges[0].end - sleepStart, 47 * 3600)

        // sport_records：同样保留 48h 窗口。
        let sportRanges = ranges.filter { $0.key == "sport_records" }
        XCTAssertEqual(sportRanges.count, 1)
        let sportStart = sportRanges[0].start
        XCTAssertLessThanOrEqual(abs(sportStart - (nowBefore - 2 * 86_400)), 5)
        XCTAssertGreaterThanOrEqual(sportRanges[0].end - sportStart, 47 * 3600)

        // steps/calories：本地整点对齐（min(localDayStart, hrStart)）并前推 3h 查询。
        let hrStart = since - 6 * 3600
        func expectedHourlyQueryStart(now: Int) -> Int {
            let rawHourlyStart = min(MiSyncEngine.startOfLocalDaySec(nowSec: now, timeZone: tz), hrStart)
            let alignedHourly = TimeUtil.floorToLocalHourSec(rawHourlyStart, timeZone: tz)
            return alignedHourly - 3 * 3600
        }
        let allowedHourlyStarts = Set([
            expectedHourlyQueryStart(now: nowBefore),
            expectedHourlyQueryStart(now: nowAfter),
        ])
        let stepsRanges = ranges.filter { $0.key == "steps" }
        let caloriesRanges = ranges.filter { $0.key == "calories" }
        XCTAssertFalse(stepsRanges.isEmpty)
        XCTAssertEqual(stepsRanges.count, caloriesRanges.count)
        for r in stepsRanges + caloriesRanges {
            XCTAssertTrue(allowedHourlyStarts.contains(r.start), "unexpected steps/calories start \(r.start)")
            XCTAssertEqual(r.start % 3600, 0)
        }

        // resting_latest 增量 limit = 7。
        let latestReq = try XCTUnwrap(transport.requests.first {
            self.path($0) == "/app/v1/data/get_latest_fitness_data"
        })
        let latestPayload = MiDataTestSupport.decryptPayload(latestReq)
        let params = latestPayload["params"] as? [[String: Any]] ?? []
        XCTAssertEqual(params.first?["key"] as? String, "resting_heart_rate")
        XCTAssertEqual(params.first?["limit"] as? Int, 7)
    }
}
