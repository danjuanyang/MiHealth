import Foundation
import XCTest
@testable import MiHealth

final class CookieJarTests: XCTestCase {
    func test_splitSetCookieHeaders_basic() {
        let parts = splitSetCookieHeaders("a=1; Path=/, b=2; Expires=Wed, 21 Oct 2026 07:28:00 GMT")
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0], "a=1; Path=/")
        XCTAssertEqual(parts[1], "b=2; Expires=Wed, 21 Oct 2026 07:28:00 GMT")
    }

    func test_set_get_find_delete() {
        let jar = SimpleCookieJar()
        jar.set(name: "passToken", value: "pt_1", domain: ".xiaomi.com")
        XCTAssertEqual(jar.find("passToken"), "pt_1")
        let header = jar.cookieHeader(for: "https://account.xiaomi.com/pass/serviceLogin")
        XCTAssertEqual(header, "passToken=pt_1")

        jar.delete(name: "passToken")
        XCTAssertNil(jar.find("passToken"))
        XCTAssertEqual(jar.cookieHeader(for: "https://account.xiaomi.com"), "")
    }

    func test_hostOnly_cookieOnlyMatchesExactHost() {
        let jar = SimpleCookieJar()
        jar.set(name: "sid", value: "abc", domain: "account.xiaomi.com", hostOnly: true)
        XCTAssertEqual(jar.headerForHost("account.xiaomi.com"), "sid=abc")
        XCTAssertEqual(jar.headerForHost("sts-hlth.io.mi.com"), "")
        XCTAssertEqual(jar.headerForHost("login.account.xiaomi.com"), "")
    }

    func test_setOverride_replacesSubdomainOldValue() {
        let jar = SimpleCookieJar()
        jar.absorb(response: MiHttpResponse(
            status: 200, ok: true, headers: [:],
            setCookies: ["ick=old_ick; Domain=.xiaomi.com; Path=/"], text: ""
        ), requestHost: "account.xiaomi.com")
        jar.absorb(response: MiHttpResponse(
            status: 200, ok: true, headers: [:],
            setCookies: ["ick=new_ick; Domain=.xiaomi.com; Path=/"], text: ""
        ), requestHost: "account.xiaomi.com")
        // 新值应覆盖旧值且只保留一条。
        let header = jar.headerForHost("account.xiaomi.com")
        XCTAssertEqual(header, "ick=new_ick")

        // setOverride 覆盖子域 host-only 旧值。
        let jar2 = SimpleCookieJar()
        jar2.set(name: "identity_session", value: "sess_old", domain: "account.xiaomi.com", hostOnly: true)
        jar2.setOverride(name: "identity_session", value: "sess_new", domain: ".xiaomi.com")
        XCTAssertEqual(jar2.find("identity_session"), "sess_new")
        XCTAssertEqual(jar2.headerForHost("account.xiaomi.com"), "identity_session=sess_new")
        XCTAssertEqual(jar2.headerForHost("sts-hlth.io.mi.com"), "")
    }

    func test_findServiceToken_miothealth() {
        let jar = SimpleCookieJar()
        jar.absorb(response: MiHttpResponse(
            status: 200, ok: true, headers: [:],
            setCookies: ["miothealth_serviceToken=svc_1; Domain=.hlth.io.mi.com"], text: ""
        ), requestHost: "sts-hlth.io.mi.com")
        XCTAssertEqual(jar.findServiceToken("miothealth"), "svc_1")
        XCTAssertEqual(jar.findServiceToken(), "svc_1")

        // 通用 serviceToken 仅在 mi.com 域下被接受。
        let jar2 = SimpleCookieJar()
        jar2.set(name: "serviceToken", value: "svc_generic", domain: ".mi.com")
        XCTAssertEqual(jar2.findServiceToken(), "svc_generic")
    }

    func test_emptyAndExpiredValuesDeleteCookie() {
        let jar = SimpleCookieJar()
        jar.set(name: "userId", value: "123", domain: ".xiaomi.com")
        jar.set(name: "userId", value: "", domain: ".xiaomi.com")
        XCTAssertNil(jar.find("userId"))

        jar.set(name: "cUserId", value: "c_1", domain: ".xiaomi.com")
        jar.set(name: "cUserId", value: "EXPIRED", domain: ".xiaomi.com")
        XCTAssertNil(jar.find("cUserId"))

        // Max-Age=0 或已过期的 Expires 都删除；域级过期会清扫同名 host-only/子域条目。
        jar.absorb(response: MiHttpResponse(
            status: 200, ok: true, headers: [:],
            setCookies: [
                "passToken=pt_x; Domain=.xiaomi.com",
                "passToken=; Domain=.xiaomi.com; Max-Age=0",
            ], text: ""
        ), requestHost: "account.xiaomi.com")
        XCTAssertNil(jar.find("passToken"))

        // 子域 host-only 的 EXPIRED 不得清掉父域 `.xiaomi.com` 的 Cookie。
        jar.set(name: "passToken", value: "pt_parent", domain: ".xiaomi.com")
        jar.absorb(response: MiHttpResponse(
            status: 200, ok: true, headers: [:],
            setCookies: ["passToken=; Path=/"], text: ""
        ), requestHost: "account.xiaomi.com")
        XCTAssertEqual(jar.find("passToken"), "pt_parent")

        jar.set(name: "ick", value: "v", domain: ".xiaomi.com")
        jar.absorb(response: MiHttpResponse(
            status: 200, ok: true, headers: [:],
            setCookies: ["ick=; Domain=.xiaomi.com; Expires=Thu, 01 Jan 1970 00:00:00 GMT"], text: ""
        ), requestHost: "account.xiaomi.com")
        XCTAssertNil(jar.find("ick"))
    }

    func test_absorb_rejectsOffDomainInjection() {
        let jar = SimpleCookieJar()
        jar.absorb(response: MiHttpResponse(
            status: 200, ok: true, headers: [:],
            setCookies: ["evil=1; Domain=.evil.example.com"], text: ""
        ), requestHost: "account.xiaomi.com")
        XCTAssertNil(jar.find("evil"))
        XCTAssertEqual(jar.headerForHost("evil.example.com"), "")
    }

    func test_allowsXiaomiSiblingDomain() {
        let jar = SimpleCookieJar()
        jar.absorb(response: MiHttpResponse(
            status: 200, ok: true, headers: [:],
            setCookies: ["miothealth_serviceToken=svc_2; Domain=.hlth.io.mi.com"], text: ""
        ), requestHost: "sts-hlth.io.mi.com")
        XCTAssertEqual(jar.findServiceToken("miothealth"), "svc_2")
        XCTAssertEqual(jar.headerForHost("sg.hlth.io.mi.com"), "miothealth_serviceToken=svc_2")
    }

    func test_isAllowedXiaomiHost() {
        XCTAssertTrue(isAllowedXiaomiHost("https://account.xiaomi.com/pass/serviceLogin"))
        XCTAssertTrue(isAllowedXiaomiHost("https://sts-hlth.io.mi.com/healthapp/sts"))
        XCTAssertFalse(isAllowedXiaomiHost("http://account.xiaomi.com/pass/serviceLogin"))
        XCTAssertFalse(isAllowedXiaomiHost("https://evil.example.com/"))
        XCTAssertFalse(isAllowedXiaomiHost("https://notxiaomi.com/"))
        XCTAssertFalse(isAllowedXiaomiHost("not a url"))
    }

    func test_authConstants_and_helpers() {
        XCTAssertEqual(DEFAULT_SID, "miothealth")
        XCTAssertEqual(DEFAULT_STS_CALLBACK, "https://sts-hlth.io.mi.com/healthapp/sts")
        XCTAssertEqual(ACCOUNT_DOMAIN, "https://account.xiaomi.com")
        XCTAssertEqual(XIAOMI_JSON_PREFIX, "&&&START&&&")
        XCTAssertEqual(stripXiaomiJsonPrefix("  &&&START&&&{\"a\":1}  "), "{\"a\":1}")
        XCTAssertEqual(stripXiaomiJsonPrefix("{\"a\":1}"), "{\"a\":1}")
        XCTAssertEqual(extractRawNonce("{\"nonce\":9007199254740993123}"), "9007199254740993123")
        XCTAssertEqual(extractRawNonce("{\"nonce\": -42 }"), "-42")
        XCTAssertEqual(absAccountUrl("/pass/getCode"), "https://account.xiaomi.com/pass/getCode")
        XCTAssertEqual(absAccountUrl("pass/getCode"), "https://account.xiaomi.com/pass/getCode")
        XCTAssertEqual(absAccountUrl("https://x.com/a"), "https://x.com/a")
        XCTAssertEqual(normalizeCookieDomain(".Xiaomi.COM"), "xiaomi.com")
        XCTAssertTrue(isValidTokenValue("abc"))
        XCTAssertFalse(isValidTokenValue(""))
        XCTAssertFalse(isValidTokenValue("expired"))
        XCTAssertFalse(isValidTokenValue("   "))
    }

    func test_fetchWithJar_attachesUAAndCookieAndAbsorbsSetCookie() async throws {
        final class CapturingTransport: MiHttpTransport {
            var captured: MiHttpRequest?
            func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
                captured = req
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["userId=456; Domain=.xiaomi.com"], text: "{}"
                )
            }
        }
        let transport = CapturingTransport()
        let jar = SimpleCookieJar()
        jar.set(name: "deviceId", value: "wb_x", domain: ".xiaomi.com")
        let res = try await fetchWithJar(
            transport: transport, jar: jar,
            url: "https://account.xiaomi.com/pass/serviceLoginAuth2",
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: "sid=miothealth"
        )
        XCTAssertEqual(res.status, 200)
        let req = try XCTUnwrap(transport.captured)
        XCTAssertEqual(req.url, "https://account.xiaomi.com/pass/serviceLoginAuth2")
        XCTAssertEqual(req.method, "POST")
        XCTAssertEqual(req.body, "sid=miothealth")
        XCTAssertEqual(req.redirect, .manual)
        XCTAssertEqual(req.timeoutMs, 30_000)
        XCTAssertEqual(req.headers["User-Agent"], DEFAULT_PASSPORT_UA)
        XCTAssertTrue(req.headers["Cookie"]?.contains("deviceId=wb_x") ?? false)
        XCTAssertEqual(jar.find("userId"), "456")
    }
}
