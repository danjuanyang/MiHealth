import Foundation
import XCTest
@testable import MiHealth

/// 测试用 URLProtocol：按请求路径/URL 返回预设响应或抛错。
final class MiHttpMockURLProtocol: URLProtocol {
    struct Stub {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        var error: Error? = nil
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

    func test_urlSessionTransport_manualRedirectKeeps3xxAndLocation() async throws {
        let transport = makeTransport()
        MiHttpMockURLProtocol.handler = { _ in
            MiHttpMockURLProtocol.Stub(
                status: 302,
                headers: ["Location": "https://sts-hlth.io.mi.com/healthapp/sts"],
                body: Data()
            )
        }
        let res = try await transport.request(MiHttpRequest(
            url: "https://account.xiaomi.com/pass/serviceLoginAuth2",
            method: "GET",
            redirect: .manual
        ))
        XCTAssertEqual(res.status, 302)
        XCTAssertFalse(res.ok)
        XCTAssertEqual(res.headers["location"], "https://sts-hlth.io.mi.com/healthapp/sts")
    }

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
