import Foundation
import XCTest
@testable import MiHealth

/// 脚本化 mock transport：按顺序从 handler 获取响应；记录所有请求。
final class PassportScriptedTransport: MiHttpTransport {
    private let lock = NSLock()
    private var handler: (MiHttpRequest) throws -> MiHttpResponse
    private(set) var requests: [MiHttpRequest] = []

    init(handler: @escaping (MiHttpRequest) throws -> MiHttpResponse) {
        self.handler = handler
    }

    func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
        lock.lock()
        requests.append(req)
        let h = handler
        lock.unlock()
        return try h(req)
    }

    func setHandler(_ h: @escaping (MiHttpRequest) throws -> MiHttpResponse) {
        lock.lock()
        handler = h
        lock.unlock()
    }
}

final class PassportAuthTests: XCTestCase {
    private func jsonResponse(_ obj: [String: Any], status: Int = 200, extraHeaders: [String: String] = [:], setCookies: [String] = [], prefix: Bool = true) -> MiHttpResponse {
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [])
        let json = String(data: data, encoding: .utf8)!
        let text = prefix ? "\(XIAOMI_JSON_PREFIX)\(json)" : json
        return MiHttpResponse(
            status: status, ok: (200..<300).contains(status),
            headers: extraHeaders, setCookies: setCookies, text: text
        )
    }

    // MARK: 共享脚本

    /// 标准登录脚本：serviceLogin → serviceLoginAuth2(code 0) → STS 302→200。
    private func makeLoginHandler(
        regionParam: String = "p_idc=Singapore",
        auth2Override: [String: Any]? = nil,
        passToken: String = "pt_1",
        finalServiceToken: String = "svc_1",
        captchaRequired: Bool = false,
        seenURLs: @escaping (String) -> Void = { _ in }
    ) -> (MiHttpRequest) throws -> MiHttpResponse {
        return { req in
            seenURLs(req.url)
            if req.url.contains("/pass/serviceLogin?sid=miothealth") {
                return self.jsonResponse([
                    "_sign": "sign_1",
                    "qs": "?sid=miothealth&_json=true",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                if let override = auth2Override {
                    return self.jsonResponse(override)
                }
                if captchaRequired {
                    return self.jsonResponse(["code": 87001, "captchaUrl": "/pass/getCode?icodeType=login"])
                }
                return self.jsonResponse([
                    "code": 0,
                    "userId": "777001",
                    "cUserId": "c_777001",
                    "ssecurity": "ssec_1",
                    "passToken": passToken,
                    "nonce": 12345,
                    "location": "https://sts-hlth.io.mi.com/healthapp/sts?\(regionParam)",
                ], setCookies: ["passToken=\(passToken); Domain=.xiaomi.com"])
            }
            if req.url.contains("/pass/getCode") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: ["ick": "ick_login_cap"],
                    setCookies: ["ick=ick_login_cap; Domain=.xiaomi.com"], text: "", bytes: Data([5, 6, 7])
                )
            }
            if req.url.contains("sts-hlth.io.mi.com/healthapp/sts") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=\(finalServiceToken); Domain=.hlth.io.mi.com"], text: "ok"
                )
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.url)"])
        }
    }

    // MARK: 用例 1: 登录成功

    func test_login_success() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport(handler: makeLoginHandler(regionParam: "p_idc=Singapore"))

        let outcome = try await PassportAuth.loginWithPassword(
            email: "user@example.com", password: "secret", existingDeviceId: "wb_test",
            transport: transport, store: store
        )
        guard case .success(let creds) = outcome else {
            return XCTFail("expected success, got \(outcome)")
        }
        XCTAssertEqual(creds.userId, "777001")
        XCTAssertEqual(creds.ssecurity, "ssec_1")
        XCTAssertEqual(creds.serviceToken, "svc_1")
        XCTAssertEqual(creds.passToken, "pt_1")
        XCTAssertEqual(creds.deviceId, "wb_test")
        XCTAssertEqual(creds.region, "sg")
        XCTAssertEqual(creds.cUserId, "c_777001")

        // 检查 serviceLoginAuth2 表单字段与 hash。
        let auth2Req = try XCTUnwrap(transport.requests.first { $0.url.contains("/pass/serviceLoginAuth2") })
        XCTAssertEqual(auth2Req.method, "POST")
        let body = auth2Req.body ?? ""
        XCTAssertTrue(body.contains("sid=miothealth"))
        XCTAssertTrue(body.contains("hash=\(MiCrypto.md5HexUpper("secret"))"))
        XCTAssertTrue(body.contains("user=user%40example.com"))
        XCTAssertTrue(body.contains("_sign=sign_1"))
        XCTAssertTrue(body.contains("_json=true"))
        XCTAssertTrue(body.contains("_locale=en"))
        XCTAssertTrue(body.contains("callback=https%3A%2F%2Fsts-hlth.io.mi.com%2Fhealthapp%2Fsts"))
        XCTAssertTrue(body.contains("qs=%3Fsid%3Dmiothealth%26_json%3Dtrue"))

        // 检查 STS 请求带 clientSign；独立 stsJar 不应带 account.xiaomi.com 的 passToken/userId。
        let stsReq = try XCTUnwrap(transport.requests.first { $0.url.contains("sts-hlth.io.mi.com/healthapp/sts") })
        XCTAssertTrue(stsReq.url.contains("clientSign="))
        XCTAssertTrue(stsReq.url.contains("_userIdNeedEncrypt=true"))
        let stsCookie = stsReq.headers["Cookie"] ?? ""
        XCTAssertFalse(stsCookie.contains("passToken="))
        XCTAssertFalse(stsCookie.contains("userId="))
    }

    // MARK: 用例 2: 需要图形验证码

    func test_login_captcha_required() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport(handler: makeLoginHandler(captchaRequired: true))

        let first = try await PassportAuth.loginWithPassword(
            email: "cap@example.com", password: "secret", existingDeviceId: "wb_cap",
            transport: transport, store: store
        )
        guard case .challenge(let ch) = first else {
            return XCTFail("expected challenge")
        }
        XCTAssertEqual(ch.type, "captcha")
        XCTAssertFalse(ch.challengeId.isEmpty)
        XCTAssertNotNil(ch.captchaImageBase64)
        XCTAssertFalse(ch.captchaImageBase64?.isEmpty ?? true)
        XCTAssertNotNil(store.get(ch.challengeId))

        // 第二次提交验证码成功。
        transport.setHandler(makeLoginHandler(regionParam: "p_idc=Europe"))
        let second = try await PassportAuth.loginWithPassword(
            email: "cap@example.com", password: "secret", existingDeviceId: "wb_cap",
            captcha: (challengeId: ch.challengeId, code: "Z9K2"),
            transport: transport, store: store
        )
        guard case .success(let creds) = second else {
            return XCTFail("expected success after captcha")
        }
        XCTAssertEqual(creds.region, "de")
        XCTAssertEqual(creds.serviceToken, "svc_1")
        let auth2Req = try XCTUnwrap(transport.requests.last { $0.url.contains("/pass/serviceLoginAuth2") })
        XCTAssertTrue(auth2Req.body?.contains("captCode=Z9K2") ?? false)
        // challenge 已消费。
        XCTAssertNil(store.get(ch.challengeId))
    }

    // MARK: 用例 3: 密码错误

    func test_login_wrong_password() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport(handler: makeLoginHandler(auth2Override: [
            "code": 70016, "desc": "Bad password",
        ]))
        do {
            _ = try await PassportAuth.loginWithPassword(
                email: "x@example.com", password: "wrong", existingDeviceId: "wb_x",
                transport: transport, store: store
            )
            XCTFail("expected MiAuthError.api")
        } catch let error as MiAuthError {
            guard case .api(let code, let message) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertEqual(code, 70016)
            XCTAssertEqual(message, "Bad password")
        }
    }

    // MARK: 用例 4: 刷新会话保留旧 passToken

    func test_refresh_session() async throws {
        let current = MiCredentials(
            userId: "888", ssecurity: "ssec_old", serviceToken: "svc_old",
            passToken: "pt_old", deviceId: "wb_ref", region: "sg", cUserId: "c_888"
        )
        let transport = PassportScriptedTransport { req in
            if req.url.contains("/pass/serviceLogin?") {
                XCTAssertTrue(req.url.contains("sid=miothealth"))
                XCTAssertTrue(req.url.contains("_json=true"))
                XCTAssertTrue(req.url.contains("d=wb_ref"))
                XCTAssertTrue(req.headers["Cookie"]?.contains("passToken=pt_old") ?? false)
                XCTAssertTrue(req.headers["Cookie"]?.contains("userId=888") ?? false)
                return self.jsonResponse([
                    "code": 0,
                    "location": "https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Singapore",
                    "ssecurity": "ssec_new",
                    "passToken": "pt_rotated",
                    "userId": "888",
                ], extraHeaders: ["re-pass-token": "not-matching-md5"])
            }
            if req.url.contains("sts-hlth.io.mi.com/healthapp/sts") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=svc_new; Domain=.hlth.io.mi.com"], text: "ok"
                )
            }
            return self.jsonResponse(["code": -1])
        }
        let refreshed = try await PassportAuth.refreshSession(current, transport: transport)
        XCTAssertEqual(refreshed.serviceToken, "svc_new")
        XCTAssertEqual(refreshed.ssecurity, "ssec_new")
        XCTAssertEqual(refreshed.passToken, "pt_old")
        XCTAssertEqual(refreshed.region, "sg")
        XCTAssertEqual(refreshed.cUserId, "c_888")
        XCTAssertEqual(refreshed.userId, "888")
        XCTAssertEqual(refreshed.deviceId, "wb_ref")
    }

    // MARK: 用例 5: 区域发现选最新 shard

    func test_discover_region_picks_newest_shard() async throws {
        let ssecurity = MiCrypto.base64(Data("ssec-region-test-0123456789".utf8))
        let credentials = MiCredentials(
            userId: "123", ssecurity: ssecurity, serviceToken: "svc", passToken: "pt",
            deviceId: "wb_1", region: "cn", cUserId: nil
        )
        let nowSec = 1_796_800_000

        final class RegionTransport: MiHttpTransport {
            let ssecurity: String
            private let lock = NSLock()
            private var hosts: [String] = []
            private var timeouts: [Int] = []
            init(ssecurity: String) { self.ssecurity = ssecurity }
            func record(host: String, timeoutMs: Int) {
                lock.lock(); hosts.append(host); timeouts.append(timeoutMs); lock.unlock()
            }
            func hostSnapshot() -> [String] {
                lock.lock(); defer { lock.unlock() }; return hosts
            }
            func timeoutSnapshot() -> [Int] {
                lock.lock(); defer { lock.unlock() }; return timeouts
            }
            func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
                let host = URL(string: req.url)?.host ?? ""
                record(host: host, timeoutMs: req.timeoutMs)
                let form = (req.body ?? "").split(separator: "&").reduce(into: [String: String]()) { acc, part in
                    let kv = part.split(separator: "=", maxSplits: 1).map { String($0) }
                    if kv.count == 2 {
                        acc[kv[0]] = kv[1].removingPercentEncoding ?? kv[1]
                    }
                }
                let nonce = form["_nonce"] ?? ""
                let signedNonce = MiCrypto.computeSignedNonce(ssecurityBase64: self.ssecurity, nonceBase64: nonce)
                let dataList: [[String: Any]]
                switch host {
                case "hlth.io.mi.com":
                    dataList = [["key": "sleep", "time": 1763441220, "value": "{\"duration\":22}"]]
                case "sg.hlth.io.mi.com":
                    dataList = [["key": "sleep", "time": 1796795160, "value": "{\"duration\":420}"]]
                default:
                    dataList = []
                }
                let plain: [String: Any] = ["code": 0, "result": ["data_list": dataList]]
                let plaintext = String(data: try! JSONSerialization.data(withJSONObject: plain), encoding: .utf8)!
                let cipher = MiCrypto.rc4Transform(signedNonceBase64: signedNonce, payload: Data(plaintext.utf8))
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:], setCookies: [],
                    text: MiCrypto.base64(cipher), bytes: nil
                )
            }
        }

        let transport = RegionTransport(ssecurity: ssecurity)
        let region = try await PassportAuth.discoverRegion(
            credentials, transport: transport, nowSec: nowSec, timeoutMs: 5_000
        )
        XCTAssertEqual(region, "sg")
        let hosts = transport.hostSnapshot()
        XCTAssertTrue(hosts.contains("hlth.io.mi.com"))
        XCTAssertTrue(hosts.contains("sg.hlth.io.mi.com"))
        XCTAssertEqual(hosts.count, 6)
        let timeouts = transport.timeoutSnapshot()
        XCTAssertTrue(timeouts.allSatisfy { $0 == 5_000 })
    }

    // MARK: 用例 6: 刷新被拒 → auth expired

    func test_refresh_rejected_auth_expired() async throws {
        let current = MiCredentials(
            userId: "888", ssecurity: "ssec_old", serviceToken: "svc_old",
            passToken: "pt_old", deviceId: "wb_ref", region: "sg"
        )
        let transport = PassportScriptedTransport { _ in
            self.jsonResponse(["code": 70016, "desc": "Auth expired"])
        }
        do {
            _ = try await PassportAuth.refreshSession(current, transport: transport)
            XCTFail("expected MiAuthError.expired")
        } catch let error as MiAuthError {
            guard case .expired(let msg) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(msg.contains("70016"))
        }
    }

    // MARK: 附加：OTP 挑战分支 & 安全校验

    func test_login_otp_challenge() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport(handler: makeLoginHandler(auth2Override: [
            "code": 0,
            "userId": "999",
            "notificationUrl": "https://account.xiaomi.com/identity/authStart?context=ctx_1&sid=miothealth&flag=4",
        ]))
        let outcome = try await PassportAuth.loginWithPassword(
            email: "phone@example.com", password: "secret", existingDeviceId: "wb_otp",
            transport: transport, store: store, autoSendOtp: false
        )
        guard case .challenge(let ch) = outcome else {
            return XCTFail("expected challenge")
        }
        XCTAssertEqual(ch.type, "otp")
        XCTAssertEqual(ch.channel, "phone")
        XCTAssertEqual(ch.availableChannels, ["phone"])
        XCTAssertEqual(ch.notificationUrl, "https://account.xiaomi.com/identity/authStart?context=ctx_1&sid=miothealth&flag=4")
        let session = try XCTUnwrap(store.get(ch.challengeId))
        XCTAssertEqual(session.userId, "999")
        XCTAssertEqual(session.deviceId, "wb_otp")
    }

    // MARK: 附加：OTP 挑战自动发码与无密码验证码登录

    func test_login_otp_challenge_autoSendsWithFallback() async throws {
        let store = AuthChallengeStore()
        let baseHandler = makeLoginHandler(auth2Override: [
            "code": 0,
            "userId": "999",
            "notificationUrl": "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_auto&sid=miothealth&flag=4",
        ])
        let transport = PassportScriptedTransport { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 4, "options": [4, 8]],
                    setCookies: ["identity_session=sess_auto; Domain=.xiaomi.com"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyPhone?_flag=4") {
                return self.jsonResponse(["code": 0, "phone": "+86 138****8888"])
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "au***@example.com"])
            }
            if req.url.contains("/identity/auth/sendPhoneTicket") {
                return self.jsonResponse(["code": 87001, "captchaUrl": "/pass/getCode?icodeType=identity"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            return try baseHandler(req)
        }
        let outcome = try await PassportAuth.loginWithPassword(
            email: "phone@example.com", password: "secret", existingDeviceId: "wb_otp_auto",
            transport: transport, store: store
        )
        guard case .challenge(let ch) = outcome else {
            return XCTFail("expected challenge")
        }
        // 默认自动发码：SMS 走 87001 → 回退 email 发送成功（延迟取图，不消耗 ick）。
        XCTAssertEqual(ch.type, "otp")
        XCTAssertEqual(ch.channel, "email")
        XCTAssertEqual(ch.availableChannels, ["phone", "email"])
        XCTAssertEqual(ch.maskedTarget, "au***@example.com")
        XCTAssertTrue(ch.message.contains("au***@example.com"))
        XCTAssertNil(ch.otpSendNeedsCaptcha)
        XCTAssertNotNil(store.get(ch.challengeId)?.sentFlag)
    }

    func test_loginWithOtp_submitsEmptyHashAndUsesServerNotificationUrl() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport(handler: makeLoginHandler(auth2Override: [
            "code": 0,
            "userId": "888",
            "notificationUrl": "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_pwdless&sid=miothealth&flag=8",
        ]))
        let outcome = try await PassportAuth.loginWithOtp(
            email: "user@example.com", existingDeviceId: "wb_pwdless",
            transport: transport, store: store, autoSendOtp: false
        )
        guard case .challenge(let ch) = outcome else {
            return XCTFail("expected challenge")
        }
        XCTAssertEqual(ch.type, "otp")
        XCTAssertEqual(ch.channel, "email")
        XCTAssertTrue(ch.notificationUrl?.contains("context=ctx_pwdless") ?? false)
        let auth2Req = try XCTUnwrap(transport.requests.first { $0.url.contains("/pass/serviceLoginAuth2") })
        XCTAssertTrue(auth2Req.body?.contains("hash=&") ?? false)
        XCTAssertTrue(auth2Req.body?.contains("user=user%40example.com") ?? false)
    }

    func test_login_codeZeroWithoutLocation_throwsExpiredNotApiZero() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport(handler: makeLoginHandler(auth2Override: [
            "code": 0,
            "desc": "",
        ]))
        do {
            _ = try await PassportAuth.loginWithPassword(
                email: "zero@example.com", password: "secret", existingDeviceId: "wb_zero",
                transport: transport, store: store
            )
            XCTFail("expected expired")
        } catch let error as MiAuthError {
            guard case .expired = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }

    func test_sts_blocks_non_xiaomi_redirect() async throws {
        let current = MiCredentials(
            userId: "1", ssecurity: "s", serviceToken: "svc", passToken: "pt",
            deviceId: "wb_1", region: "sg"
        )
        let transport = PassportScriptedTransport { req in
            if req.url.contains("/pass/serviceLogin?") {
                return self.jsonResponse([
                    "code": 0,
                    "location": "https://sts-hlth.io.mi.com/healthapp/sts?ticket=1",
                    "ssecurity": "s",
                    "userId": "1",
                ])
            }
            return MiHttpResponse(
                status: 302, ok: false,
                headers: ["location": "https://evil.example.com/steal-cookies"],
                setCookies: [], text: ""
            )
        }
        do {
            _ = try await PassportAuth.refreshSession(current, transport: transport)
            XCTFail("expected blocked redirect error")
        } catch let error as MiAuthError {
            guard case .network(let msg) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(msg.contains("Blocked unexpected STS redirect host"))
        }
    }

    func test_captcha_challenge_session_expired() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport(handler: makeLoginHandler())
        do {
            _ = try await PassportAuth.loginWithPassword(
                email: "a@b.com", password: "x", existingDeviceId: "wb_a",
                captcha: (challengeId: "missing", code: "1234"),
                transport: transport, store: store
            )
            XCTFail("expected expired error")
        } catch let error as MiAuthError {
            guard case .expired = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }
}
