import XCTest
@testable import MiHealthCore

final class MiDataClientTests: XCTestCase {
    private actor RequestRecorder {
        private var items: [MiHttpRequest] = []
        func append(_ req: MiHttpRequest) { items.append(req) }
        func count() -> Int { items.count }
    }

    private final class MockTransport: MiHttpTransport, @unchecked Sendable {
        private let handler: (MiHttpRequest) throws -> MiHttpResponse
        private let recorder = RequestRecorder()

        init(handler: @escaping (MiHttpRequest) throws -> MiHttpResponse) {
            self.handler = handler
        }

        func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
            await recorder.append(req)
            return try handler(req)
        }

        func requestCount() async -> Int {
            await recorder.count()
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

    private func makeCredentials() -> MiCredentials { credentials }

    private func encryptedResponse(signedNonce: String, json: String) throws -> String {
        let cipher = try XiaomiCrypto.rc4Transform(
            signedNonceBase64: signedNonce,
            payload: XiaomiCrypto.utf8Bytes(json)
        )
        return XiaomiCrypto.base64(cipher)
    }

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

    func testRegionHostAndCookieSplitting() {
        XCTAssertEqual(MiDataClient.host(for: "cn"), "hlth.io.mi.com")
        XCTAssertEqual(MiDataClient.host(for: "CN"), "hlth.io.mi.com")
        XCTAssertEqual(MiDataClient.host(for: "de"), "de.hlth.io.mi.com")
        let combined = "a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/, b=2; Path=/"
        XCTAssertEqual(
            splitSetCookieHeaders(combined),
            ["a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/", "b=2; Path=/"]
        )
        XCTAssertEqual(splitSetCookieHeaders(nil), [])
    }

    func testMiJSONRoundTrip() {
        let json = MiJSON.object([
            "code": .number(0),
            "result": .object([
                "data_list": .array([
                    .object(["time": .number(1797985800), "value": .string("{\"hr\":62}")]),
                ]),
            ]),
        ])
        let text = json.jsonString()
        let parsed = MiJSON.parse(text)
        XCTAssertEqual(parsed, json)
        XCTAssertEqual(parsed?["result"]?["data_list"]?.arrayValue?.first?["time"]?.intValue, 1797985800)
        XCTAssertNil(MiJSON.parse("{invalid"))
    }

    func testEncryptedPostDecryptsResponse() async throws {
        let ssecurity = credentials.ssecurity
        let transport = MockTransport { req in
            XCTAssertEqual(req.url, "https://hlth.io.mi.com/app/v1/data/get_fitness_data_by_time")
            XCTAssertEqual(req.method, "POST")
            XCTAssertTrue((req.headers["Cookie"] ?? "").contains("auth_key="))
            let form = self.parseForm(req.body ?? "")
            let nonce = form["_nonce"]!
            let signed = try XiaomiCrypto.computeSignedNonce(ssecurityBase64: ssecurity, nonceBase64: nonce)
            let body = try self.encryptedResponse(
                signedNonce: signed,
                json: "{\"code\":0,\"result\":{\"data_list\":[],\"has_more\":false}}"
            )
            return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: body)
        }
        let client = MiDataClient(credentials: credentials, transport: transport)
        let res = try await client.encryptedPost(
            path: "/app/v1/data/get_fitness_data_by_time",
            payload: .object([("key", .string("heart_rate")), ("start_time", .number(1797980000))])
        )
        XCTAssertEqual(res["code"]?.intValue, 0)
        let n1 = await transport.requestCount()
        XCTAssertEqual(n1, 1)
    }

    func testFetchAllByTimePagination() async throws {
        let ssecurity = credentials.ssecurity
        var page = 0
        let transport = MockTransport { req in
            let form = self.parseForm(req.body ?? "")
            let signed = try XiaomiCrypto.computeSignedNonce(ssecurityBase64: ssecurity, nonceBase64: form["_nonce"]!)
            let body: String
            if page == 0 {
                page += 1
                body = try self.encryptedResponse(
                    signedNonce: signed,
                    json: "{\"code\":0,\"result\":{\"data_list\":[{\"time\":100,\"value\":\"{\\\"bpm\\\":62}\"}],\"has_more\":true,\"next_key\":\"cursor-2\"}}"
                )
            } else {
                body = try self.encryptedResponse(
                    signedNonce: signed,
                    json: "{\"code\":0,\"result\":{\"data_list\":[{\"time\":200,\"value\":\"{\\\"bpm\\\":65}\"}],\"has_more\":false}}"
                )
            }
            return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: body)
        }
        let client = MiDataClient(credentials: credentials, transport: transport)
        let rows = try await client.fetchAllByTime(key: "heart_rate", startSec: 0, endSec: 300)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].time, 100)
        XCTAssertEqual(rows[1].value, "{\"bpm\":65}")
        let n2 = await transport.requestCount()
        XCTAssertEqual(n2, 2)
    }

    func testAuthExpiredAndPlainJsonError() async throws {
        let transport403 = MockTransport { _ in
            MiHttpResponse(status: 403, ok: false, headers: [:], setCookies: [], text: "denied")
        }
        let client403 = MiDataClient(credentials: credentials, transport: transport403)
        do {
            _ = try await client403.encryptedPost(path: "/x", payload: .object([:]))
            XCTFail("expected MiAuthExpiredError")
        } catch is MiAuthExpiredError {
            // expected
        }

        let plainError = MockTransport { _ in
            MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "{\"code\":401,\"message\":\"token expired\"}")
        }
        let clientPlain = MiDataClient(credentials: credentials, transport: plainError)
        do {
            _ = try await clientPlain.encryptedPost(path: "/x", payload: .object([:]))
            XCTFail("expected MiAuthExpiredError")
        } catch is MiAuthExpiredError {
            // expected
        }
    }
}
