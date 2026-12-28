import Foundation
import XCTest
@testable import MiHealth

/// 测试用 URLProtocol：按请求 URL 返回预设响应、抛错，或通过 `wasRedirectedTo` 触发 URLSession 重定向 delegate。
final class MiHttpMockURLProtocol: URLProtocol {
    struct Stub {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        var error: Error? = nil
        /// 非 nil 时调用 `wasRedirectedTo` 触发 `URLSessionTaskDelegate.willPerformHTTPRedirection`。
        var redirectRequest: URLRequest? = nil
    }

    static var handler: ((URLRequest) -> Stub)?
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        MiHttpMockURLProtocol.lock.lock()
        let h = MiHttpMockURLProtocol.handler
        MiHttpMockURLProtocol.lock.unlock()
        guard let handler = h else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let stub = handler(request)
        if let err = stub.error {
            client?.urlProtocol(self, didFailWithError: err)
            return
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: stub.status, httpVersion: "HTTP/1.1", headerFields: stub.headers
        )!
        if let redirectRequest = stub.redirectRequest {
            // 触发 URLSession 的 willPerformHTTPRedirection 回调：
            // delegate 返回 nil（取消重定向）时，任务以该 3xx 响应结束；返回 request 时系统自动跟随。
            client?.urlProtocol(self, wasRedirectedTo: redirectRequest, redirectResponse: response,
                                cacheStoragePolicy: .notAllowed)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class MiHttpTests: XCTestCase {
    private func makeTransport() -> URLSessionHttpTransport {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MiHttpMockURLProtocol.self]
        return URLSessionHttpTransport(configuration: config)
    }

    override func tearDown() {
        MiHttpMockURLProtocol.handler = nil
        super.tearDown()
    }

    func test_splitSetCookieHeaders_preservesExpiresComma() {
        let raw = "a=1; Path=/, b=2; Expires=Wed, 21 Oct 2026 07:28:00 GMT"
        let parts = splitSetCookieHeaders(raw)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0], "a=1; Path=/")
        XCTAssertEqual(parts[1], "b=2; Expires=Wed, 21 Oct 2026 07:28:00 GMT")
    }

    func test_splitSetCookieHeaders_emptyAndSingle() {
        XCTAssertTrue(splitSetCookieHeaders(nil).isEmpty)
        XCTAssertTrue(splitSetCookieHeaders("").isEmpty)
        XCTAssertEqual(splitSetCookieHeaders("sid=abc; Path=/; HttpOnly"), ["sid=abc; Path=/; HttpOnly"])
    }

    func test_splitSetCookieHeaders_multipleWithExpires() {
        let raw = "a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT, b=2, c=3; Max-Age=0"
        let parts = splitSetCookieHeaders(raw)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0], "a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT")
        XCTAssertEqual(parts[1], "b=2")
        XCTAssertEqual(parts[2], "c=3; Max-Age=0")
    }

    func test_urlSessionTransport_lowercasesHeadersAndSplitsSetCookie() async throws {
        let transport = makeTransport()
        MiHttpMockURLProtocol.handler = { req in
            XCTAssertEqual(req.url?.absoluteString, "https://account.xiaomi.com/pass/serviceLogin?sid=miothealth")
            XCTAssertEqual(req.value(forHTTPHeaderField: "X-Custom"), "v")
            return MiHttpMockURLProtocol.Stub(
                status: 200,
                headers: [
                    "Content-Type": "application/json",
                    "X-Mixed-Case": "Yes",
                    "Set-Cookie": "a=1; Path=/, b=2; Expires=Wed, 21 Oct 2026 07:28:00 GMT",
                ],
                body: Data("&&&START&&&{\"code\":0}".utf8)
            )
        }
        let res = try await transport.request(MiHttpRequest(
            url: "https://account.xiaomi.com/pass/serviceLogin?sid=miothealth",
            method: "GET",
            headers: ["X-Custom": "v"]
        ))
        XCTAssertEqual(res.status, 200)
        XCTAssertTrue(res.ok)
        XCTAssertEqual(res.headers["content-type"], "application/json")
        XCTAssertEqual(res.headers["x-mixed-case"], "Yes")
        XCTAssertNil(res.headers["set-cookie"])
        XCTAssertEqual(res.setCookies.count, 2)
        XCTAssertEqual(res.text, "&&&START&&&{\"code\":0}")
        XCTAssertNil(res.bytes)
    }

    func test_urlSessionTransport_bytesModeReturnsData() async throws {
        let transport = makeTransport()
        MiHttpMockURLProtocol.handler = { _ in
            MiHttpMockURLProtocol.Stub(status: 200, headers: [:], body: Data([1, 2, 3, 4]))
        }
        let res = try await transport.request(MiHttpRequest(
            url: "https://account.xiaomi.com/pass/getCode", method: "GET", responseType: .bytes
        ))
        XCTAssertEqual(res.bytes, Data([1, 2, 3, 4]))
        XCTAssertEqual(res.text, "")
    }

    // MARK: - 重定向：manual 必须经 delegate 阻止系统自动跟随

    func test_urlSessionTransport_manualRedirectKeeps3xxAndLocation() async throws {
        let transport = makeTransport()
        let requested = RequestLog()
        let redirectTarget = URL(string: "https://sts-hlth.io.mi.com/healthapp/sts")!
        MiHttpMockURLProtocol.handler = { req in
            requested.append(req.url?.absoluteString ?? "")
            if req.url?.host == "account.xiaomi.com" {
                var newReq = URLRequest(url: redirectTarget)
                newReq.httpMethod = "GET"
                return MiHttpMockURLProtocol.Stub(
                    status: 302,
                    headers: ["Location": redirectTarget.absoluteString],
                    body: Data(),
                    redirectRequest: newReq
                )
            }
            return MiHttpMockURLProtocol.Stub(status: 200, headers: [:], body: Data("followed".utf8))
        }
        let res = try await transport.request(MiHttpRequest(
            url: "https://account.xiaomi.com/pass/serviceLoginAuth2",
            method: "GET",
            redirect: .manual
        ))
        // 若 RedirectBlocker 未生效，URLSession 会自动跟随到 sts host 并返回 200。
        XCTAssertEqual(res.status, 302)
        XCTAssertFalse(res.ok)
        XCTAssertEqual(res.headers["location"], "https://sts-hlth.io.mi.com/healthapp/sts")
        XCTAssertEqual(requested.snapshot(), ["https://account.xiaomi.com/pass/serviceLoginAuth2"])
    }

    func test_urlSessionTransport_followSameHostKeepsCookieAndAuthorization() async throws {
        let transport = makeTransport()
        let requested = RequestLog()
        let headersAtSecondHop = RequestLog()
        let nextURL = URL(string: "https://account.xiaomi.com/identity/list")!
        MiHttpMockURLProtocol.handler = { req in
            let url = req.url?.absoluteString ?? ""
            requested.append(url)
            if url == "https://account.xiaomi.com/identity/authStart" {
                var newReq = URLRequest(url: nextURL)
                newReq.httpMethod = "GET"
                newReq.setValue(req.value(forHTTPHeaderField: "Cookie"), forHTTPHeaderField: "Cookie")
                newReq.setValue(req.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
                return MiHttpMockURLProtocol.Stub(
                    status: 302,
                    headers: ["Location": nextURL.absoluteString],
                    body: Data(),
                    redirectRequest: newReq
                )
            }
            headersAtSecondHop.append("Cookie=\(req.value(forHTTPHeaderField: "Cookie") ?? "")")
            headersAtSecondHop.append("Authorization=\(req.value(forHTTPHeaderField: "Authorization") ?? "")")
            return MiHttpMockURLProtocol.Stub(status: 200, headers: [:], body: Data("ok".utf8))
        }
        let res = try await transport.request(MiHttpRequest(
            url: "https://account.xiaomi.com/identity/authStart",
            method: "GET",
            headers: ["Cookie": "deviceId=wb_1", "Authorization": "Bearer x"],
            redirect: .follow
        ))
        XCTAssertEqual(res.status, 200)
        XCTAssertEqual(res.text, "ok")
        XCTAssertEqual(requested.snapshot(), [
            "https://account.xiaomi.com/identity/authStart",
            "https://account.xiaomi.com/identity/list",
        ])
        XCTAssertEqual(headersAtSecondHop.snapshot(), ["Cookie=deviceId=wb_1", "Authorization=Bearer x"])
    }

    func test_urlSessionTransport_followCrossHostStripsCookieAndAuthorization() async throws {
        let transport = makeTransport()
        let requested = RequestLog()
        let headersAtSecondHop = RequestLog()
        let nextURL = URL(string: "https://sts-hlth.io.mi.com/healthapp/sts?ticket=1")!
        MiHttpMockURLProtocol.handler = { req in
            let url = req.url?.absoluteString ?? ""
            requested.append(url)
            if url.hasPrefix("https://account.xiaomi.com/") {
                var newReq = URLRequest(url: nextURL)
                newReq.httpMethod = "GET"
                return MiHttpMockURLProtocol.Stub(
                    status: 302,
                    headers: ["Location": nextURL.absoluteString],
                    body: Data(),
                    redirectRequest: newReq
                )
            }
            headersAtSecondHop.append("Cookie=\(req.value(forHTTPHeaderField: "Cookie") ?? "")")
            headersAtSecondHop.append("Authorization=\(req.value(forHTTPHeaderField: "Authorization") ?? "")")
            headersAtSecondHop.append("User-Agent=\(req.value(forHTTPHeaderField: "User-Agent") ?? "")")
            return MiHttpMockURLProtocol.Stub(status: 200, headers: [:], body: Data("sts".utf8))
        }
        let res = try await transport.request(MiHttpRequest(
            url: "https://account.xiaomi.com/pass/serviceLoginAuth2",
            method: "GET",
            headers: [
                "Cookie": "deviceId=wb_1",
                "authorization": "Bearer secret",
                "User-Agent": "UA/1",
            ],
            redirect: .follow
        ))
        XCTAssertEqual(res.status, 200)
        XCTAssertEqual(res.text, "sts")
        XCTAssertEqual(requested.snapshot(), [
            "https://account.xiaomi.com/pass/serviceLoginAuth2",
            "https://sts-hlth.io.mi.com/healthapp/sts?ticket=1",
        ])
        XCTAssertEqual(headersAtSecondHop.snapshot(), ["Cookie=", "Authorization=", "User-Agent=UA/1"])
    }

    func test_urlSessionTransport_followPost302BecomesGetWithoutBody() async throws {
        let transport = makeTransport()
        let secondHop = RequestLog()
        let nextURL = URL(string: "https://sts-hlth.io.mi.com/healthapp/sts?ticket=2")!
        MiHttpMockURLProtocol.handler = { req in
            if req.url?.host == "account.xiaomi.com" {
                var newReq = URLRequest(url: nextURL)
                newReq.httpMethod = "GET"
                return MiHttpMockURLProtocol.Stub(
                    status: 302,
                    headers: ["Location": nextURL.absoluteString],
                    body: Data(),
                    redirectRequest: newReq
                )
            }
            secondHop.append("method=\(req.httpMethod ?? "")")
            secondHop.append("content-type=\(req.value(forHTTPHeaderField: "Content-Type") ?? "")")
            secondHop.append("hasBody=\(req.httpBody != nil)")
            return MiHttpMockURLProtocol.Stub(status: 200, headers: [:], body: Data("done".utf8))
        }
        let res = try await transport.request(MiHttpRequest(
            url: "https://account.xiaomi.com/pass/serviceLoginAuth2",
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: "sid=miothealth&hash=abc",
            redirect: .follow
        ))
        XCTAssertEqual(res.status, 200)
        XCTAssertEqual(res.text, "done")
        XCTAssertEqual(secondHop.snapshot(), ["method=GET", "content-type=", "hasBody=false"])
    }

    func test_urlSessionTransport_followBlocksNonXiaomiRedirect() async throws {
        let transport = makeTransport()
        let requested = RequestLog()
        let evilURL = URL(string: "https://evil.example.com/steal-cookies")!
        MiHttpMockURLProtocol.handler = { req in
            requested.append(req.url?.absoluteString ?? "")
            var newReq = URLRequest(url: evilURL)
            newReq.httpMethod = "GET"
            return MiHttpMockURLProtocol.Stub(
                status: 302,
                headers: ["Location": evilURL.absoluteString],
                body: Data(),
                redirectRequest: newReq
            )
        }
        let res = try await transport.request(MiHttpRequest(
            url: "https://sts-hlth.io.mi.com/healthapp/sts?ticket=3",
            method: "GET",
            headers: ["Cookie": "deviceId=wb_1"],
            redirect: .follow
        ))
        XCTAssertEqual(res.status, 302)
        XCTAssertEqual(res.headers["location"], "https://evil.example.com/steal-cookies")
        XCTAssertEqual(requested.snapshot(), ["https://sts-hlth.io.mi.com/healthapp/sts?ticket=3"])
    }

    // MARK: - 重定向决策纯函数

    func test_decideRedirect_pureRules() {
        let current = URL(string: "https://account.xiaomi.com/pass/serviceLoginAuth2")!

        // 非 Xiaomi host 停止跟随，保留当前 3xx。
        let blocked = URLSessionHttpTransport.decideRedirect(
            status: 302, location: "https://evil.example.com/x", currentURL: current,
            method: "GET", headers: ["Cookie": "a=1"], body: nil, hop: 0, maxHops: 10
        )
        XCTAssertFalse(blocked.follow)
        XCTAssertEqual(blocked.nextURL, current.absoluteString)
        XCTAssertEqual(blocked.headers["Cookie"], "a=1")

        // 达到最大跳数停止。
        let exhausted = URLSessionHttpTransport.decideRedirect(
            status: 302, location: "https://account.xiaomi.com/b", currentURL: current,
            method: "GET", headers: [:], body: nil, hop: 10, maxHops: 10
        )
        XCTAssertFalse(exhausted.follow)

        // 3xx 之外的状态不视为重定向。
        let notRedirect = URLSessionHttpTransport.decideRedirect(
            status: 200, location: "https://account.xiaomi.com/b", currentURL: current,
            method: "GET", headers: [:], body: nil, hop: 0, maxHops: 10
        )
        XCTAssertFalse(notRedirect.follow)

        // 相对 Location 解析为绝对地址；同 host 保留 Cookie/Authorization。
        let sameHost = URLSessionHttpTransport.decideRedirect(
            status: 302, location: "/identity/list", currentURL: current,
            method: "GET", headers: ["cookie": "a=1", "Authorization": "B"], body: nil, hop: 0, maxHops: 10
        )
        XCTAssertTrue(sameHost.follow)
        XCTAssertEqual(sameHost.nextURL, "https://account.xiaomi.com/identity/list")
        XCTAssertEqual(sameHost.method, "GET")
        XCTAssertEqual(sameHost.headers["cookie"], "a=1")
        XCTAssertEqual(sameHost.headers["Authorization"], "B")

        // 跨 host 去掉 Cookie/Authorization（大小写不敏感）。
        let crossHost = URLSessionHttpTransport.decideRedirect(
            status: 302, location: "https://sts-hlth.io.mi.com/healthapp/sts", currentURL: current,
            method: "GET", headers: ["Cookie": "a=1", "Authorization": "B", "User-Agent": "UA"],
            body: nil, hop: 0, maxHops: 10
        )
        XCTAssertTrue(crossHost.follow)
        XCTAssertNil(crossHost.headers["Cookie"])
        XCTAssertNil(crossHost.headers["Authorization"])
        XCTAssertEqual(crossHost.headers["User-Agent"], "UA")

        // POST 302 → GET，丢弃 body 与 Content-Type。
        let postToGet = URLSessionHttpTransport.decideRedirect(
            status: 302, location: "https://sts-hlth.io.mi.com/healthapp/sts", currentURL: current,
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Cookie": "a=1"],
            body: "sid=miothealth", hop: 0, maxHops: 10
        )
        XCTAssertTrue(postToGet.follow)
        XCTAssertEqual(postToGet.method, "GET")
        XCTAssertNil(postToGet.body)
        XCTAssertNil(postToGet.headers["Content-Type"])
        XCTAssertNil(postToGet.headers["Cookie"])

        // 303 即使 GET 也丢弃 body（保持 GET）。
        let seeOther = URLSessionHttpTransport.decideRedirect(
            status: 303, location: "https://account.xiaomi.com/b", currentURL: current,
            method: "PUT", headers: [:], body: "x", hop: 0, maxHops: 10
        )
        XCTAssertTrue(seeOther.follow)
        XCTAssertEqual(seeOther.method, "GET")
        XCTAssertNil(seeOther.body)
    }

    // MARK: - 网络错误映射

    func test_urlSessionTransport_mapsTimeoutError() async {
        let transport = makeTransport()
        MiHttpMockURLProtocol.handler = { _ in
            MiHttpMockURLProtocol.Stub(error: URLError(.timedOut))
        }
        do {
            _ = try await transport.request(MiHttpRequest(url: "https://account.xiaomi.com/x"))
            XCTFail("expected throw")
        } catch let error as NSError {
            let desc = error.userInfo[NSLocalizedDescriptionKey] as? String ?? error.localizedDescription
            XCTAssertTrue(desc.hasPrefix("[timeout]"), "unexpected error text: \(desc)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func test_urlSessionTransport_mapsNetworkError() async {
        let transport = makeTransport()
        MiHttpMockURLProtocol.handler = { _ in
            MiHttpMockURLProtocol.Stub(error: URLError(.notConnectedToInternet))
        }
        do {
            _ = try await transport.request(MiHttpRequest(url: "https://account.xiaomi.com/x"))
            XCTFail("expected throw")
        } catch let error as NSError {
            let desc = error.userInfo[NSLocalizedDescriptionKey] as? String ?? error.localizedDescription
            XCTAssertTrue(desc.hasPrefix("[network]"), "unexpected error text: \(desc)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}

/// 线程安全字符串日志（供 mock handler 跨线程记录）。
final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []

    func append(_ value: String) {
        lock.lock(); items.append(value); lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return items
    }
}
