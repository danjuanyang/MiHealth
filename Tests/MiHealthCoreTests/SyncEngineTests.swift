import XCTest
@testable import MiHealthCore

final class SyncEngineTests: XCTestCase {
    private actor RequestRecorder {
        private var urls: [String] = []
        func append(_ url: String) { urls.append(url) }
        func all() -> [String] { urls }
    }

    private final class MockTransport: MiHttpTransport, @unchecked Sendable {
        private let handler: (MiHttpRequest) throws -> MiHttpResponse
        private let recorder = RequestRecorder()

        init(handler: @escaping (MiHttpRequest) throws -> MiHttpResponse) {
            self.handler = handler
        }

        func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
            await recorder.append(req.url)
            return try handler(req)
        }

        func requestedURLs() async -> [String] {
            await recorder.all()
        }
    }

    private let credentials = MiCredentials(
        userId: "sample-user",
        ssecurity: "a2V5LXNzZWN1cml0eS1zYW1wbGUtMzItYnl0ZXM=",
        serviceToken: "sample-service-token",
        passToken: "sample-pass-token",
        deviceId: "wb_00112233445566778899aabb",
        region: "cn"
    )

    private func parseForm(_ body: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in body.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1)
            if kv.count == 2 {
                out[String(kv[0])] = String(kv[1]).removingPercentEncoding ?? String(kv[1])
            }
        }
        return out
    }

    /// 解密请求体，返回明文 JSON（用于在 Mock 中按 `key` 区分数据流）。
    private func decryptPayload(_ req: MiHttpRequest) throws -> String {
        let form = parseForm(req.body ?? "")
        guard let nonce = form["_nonce"], let data = form["data"] else { return "" }
        let signed = try XiaomiCrypto.computeSignedNonce(ssecurityBase64: credentials.ssecurity, nonceBase64: nonce)
        return try XiaomiCrypto.decryptMiResponseText(signedNonce: signed, responseBase64: data)
    }

    private func emptyResultResponse() -> MiHttpResponse {
        MiHttpResponse(
            status: 200,
            ok: true,
            headers: [:],
            setCookies: [],
            text: "{\"code\":0,\"result\":{\"data_list\":[],\"has_more\":false}}"
        )
    }

    // MARK: - 时间窗口

    func testStartOfLocalDaySec() {
        // 2026-12-23 00:30 UTC = 2026-12-23 08:30 UTC+8，当天起点为 2026-12-22 16:00 UTC。
        XCTAssertEqual(startOfLocalDaySec(nowSec: 1797985800, timeZone: "Asia/Shanghai"), 1797955200)
        // UTC 时区当天起点为 00:00 UTC。
        XCTAssertEqual(startOfLocalDaySec(nowSec: 1797985800, timeZone: "UTC"), 1797984000)
    }

    func testRegionNormalization() {
        XCTAssertEqual(normalizeMiRegion("cn"), "cn")
        XCTAssertEqual(normalizeMiRegion("CN"), "cn")
        XCTAssertEqual(normalizeMiRegion("tw"), "sg")
        XCTAssertEqual(normalizeMiRegion("in"), "i2")
        XCTAssertEqual(normalizeMiRegion("unknown"), "sg")
        XCTAssertEqual(miHealthHost("cn"), "hlth.io.mi.com")
        XCTAssertEqual(miHealthHost("de"), "de.hlth.io.mi.com")
    }

    // MARK: - 调度策略

    func testFailureBackoff() {
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(consecutiveFailures: 1), 300)
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(consecutiveFailures: 2), 900)
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(consecutiveFailures: 3), 3600)
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(consecutiveFailures: 9), 3600)
        XCTAssertEqual(SyncPolicy.computeSyncFailureBackoffSec(consecutiveFailures: 0), 300)
    }

    func testScheduledSyncDue() {
        let now = 1_000_000
        // 间隔为 0 或登录过期时不触发。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(.init(intervalMinutes: 0, nowSec: now)))
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(.init(intervalMinutes: 60, authExpired: true, nowSec: now)))
        // 距上次成功不足间隔时不触发。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(.init(
            intervalMinutes: 60,
            lastSyncAt: now - 1800,
            lastSyncStatus: .ok,
            nowSec: now
        )))
        // 已超过间隔则触发。
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(.init(
            intervalMinutes: 60,
            lastSyncAt: now - 7200,
            lastSyncStatus: .ok,
            nowSec: now
        )))
        // 失败后处于退避窗口内不触发。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(.init(
            intervalMinutes: 60,
            lastSyncAt: now - 7200,
            lastAttemptAt: now - 60,
            lastSyncStatus: .error,
            consecutiveFailures: 1,
            nowSec: now
        )))
        // 退避窗口结束后重新触发。
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(.init(
            intervalMinutes: 60,
            lastSyncAt: now - 7200,
            lastAttemptAt: now - 600,
            lastSyncStatus: .error,
            consecutiveFailures: 1,
            nowSec: now
        )))
        // 从未成功同步时，首次重试也要满足初始间隔。
        XCTAssertFalse(SyncPolicy.isScheduledSyncDue(.init(
            intervalMinutes: 60,
            lastAttemptAt: now - 60,
            nowSec: now
        )))
        XCTAssertTrue(SyncPolicy.isScheduledSyncDue(.init(
            intervalMinutes: 60,
            lastAttemptAt: now - 600,
            nowSec: now
        )))
    }

    func testSyncStatusRecovery() {
        let stale = SyncStatusInfo(
            lastSyncAt: 100,
            lastSyncStatus: .syncing,
            lastSyncError: "boom",
            consecutiveFailures: 2,
            authExpired: true
        )
        let recovered = SyncPolicy.recoverStaleSyncStatus(prev: stale)
        XCTAssertEqual(recovered.lastSyncStatus, .ok)

        let reset = SyncPolicy.buildAuthResetSyncStatus(prev: stale)
        XCTAssertEqual(reset.lastSyncStatus, .ok)
        XCTAssertNil(reset.lastSyncError)
        XCTAssertEqual(reset.authExpired, false)
        XCTAssertEqual(reset.consecutiveFailures, 0)

        let neverSynced = SyncStatusInfo(lastSyncStatus: .syncing)
        XCTAssertEqual(SyncPolicy.recoverStaleSyncStatus(prev: neverSynced).lastSyncStatus, .idle)
        XCTAssertEqual(SyncPolicy.buildAuthResetSyncStatus(prev: neverSynced).lastSyncStatus, .idle)
    }

    // MARK: - 同步引擎

    func testPullBatchWithEmptyCloudData() async throws {
        let transport = MockTransport { [self] _ in emptyResultResponse() }
        let batch = try await pullMiFitnessBatch(
            creds: credentials,
            days: 1,
            timeZone: "Asia/Shanghai",
            transport: transport,
            nowSec: 1797985800
        )
        XCTAssertTrue(batch.heartRate.isEmpty)
        XCTAssertTrue(batch.restingHr.isEmpty)
        XCTAssertTrue(batch.sleep.isEmpty)
        XCTAssertTrue(batch.spo2.isEmpty)
        XCTAssertTrue(batch.stress.isEmpty)
        XCTAssertTrue(batch.steps.isEmpty)
        XCTAssertTrue(batch.calories.isEmpty)
        XCTAssertTrue(batch.workouts.isEmpty)
        XCTAssertTrue(batch.failedStreams.isEmpty)
        XCTAssertNil(batch.deviceModel)

        let urls = await transport.requestedURLs()
        XCTAssertTrue(urls.contains { $0.hasSuffix("/app/v1/data/get_fitness_data_by_time") })
        XCTAssertTrue(urls.contains { $0.hasSuffix("/app/v1/data/get_latest_fitness_data") })
        XCTAssertTrue(urls.contains { $0.hasSuffix("/app/v1/data/get_sport_records_by_time") })
        XCTAssertTrue(urls.contains { $0.hasSuffix("/app/v1/source/get_source_list") })
    }

    func testNonCriticalStreamFailureIsTolerated() async throws {
        let transport = MockTransport { [self] req in
            let payload = (try? decryptPayload(req)) ?? ""
            if payload.contains("\"key\":\"stress\"") {
                return MiHttpResponse(
                    status: 200,
                    ok: true,
                    headers: [:],
                    setCookies: [],
                    text: "{\"code\":-2,\"message\":\"boom\"}"
                )
            }
            return emptyResultResponse()
        }
        let batch = try await pullMiFitnessBatch(
            creds: credentials,
            days: 1,
            timeZone: "Asia/Shanghai",
            transport: transport,
            nowSec: 1797985800
        )
        XCTAssertEqual(batch.failedStreams.count, 1)
        XCTAssertEqual(batch.failedStreams.first?.name, "stress")
        XCTAssertTrue(batch.failedStreams.first?.error.contains("boom") == true)
    }

    func testCriticalStreamFailureAbortsBatch() async throws {
        let transport = MockTransport { _ in
            MiHttpResponse(
                status: 200,
                ok: true,
                headers: [:],
                setCookies: [],
                text: "{\"code\":-2,\"message\":\"boom\"}"
            )
        }
        do {
            _ = try await pullMiFitnessBatch(
                creds: credentials,
                days: 1,
                timeZone: "Asia/Shanghai",
                transport: transport,
                nowSec: 1797985800
            )
            XCTFail("expected critical stream failure")
        } catch let error as SyncEngineError {
            XCTAssertTrue(error.description.contains("heart_rate"))
        }
    }

    func testAuthExpiredPropagates() async throws {
        let transport = MockTransport { _ in
            MiHttpResponse(status: 403, ok: false, headers: [:], setCookies: [], text: "denied")
        }
        do {
            _ = try await pullMiFitnessBatch(
                creds: credentials,
                days: 1,
                timeZone: "Asia/Shanghai",
                transport: transport,
                nowSec: 1797985800
            )
            XCTFail("expected MiAuthExpiredError")
        } catch is MiAuthExpiredError {
            // expected
        }
    }
}
