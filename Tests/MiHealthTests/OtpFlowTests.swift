import Foundation
import XCTest
@testable import MiHealth

/// OTP 登录流程测试：通过 mock transport 脚本化 Passport 响应。
final class OtpFlowTests: XCTestCase {
    private func jsonResponse(
        _ obj: [String: Any], status: Int = 200, extraHeaders: [String: String] = [:],
        setCookies: [String] = [], prefix: Bool = true
    ) -> MiHttpResponse {
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [])
        let json = String(data: data, encoding: .utf8)!
        let text = prefix ? "\(XIAOMI_JSON_PREFIX)\(json)" : json
        return MiHttpResponse(
            status: status, ok: (200..<300).contains(status),
            headers: extraHeaders, setCookies: setCookies, text: text
        )
    }

    /// 启动一个待完成的 OTP 会话（通过 password login 的 notificationUrl 分支），返回 challengeId。
    /// 默认关闭自动发码，便于各用例按脚本精确控制 send/verify 请求序列。
    private func startOtpSession(
        email: String,
        notificationUrl: String,
        transport: PassportScriptedTransport,
        store: AuthChallengeStore,
        deviceId: String = "wb_otp_test",
        ownerId: String? = nil,
        autoSendOtp: Bool = false
    ) async throws -> PendingLoginChallenge {
        transport.setHandler { req in
            if req.url.contains("/pass/serviceLogin?sid=miothealth") {
                return self.jsonResponse([
                    "_sign": "sign_1",
                    "qs": "?sid=miothealth&_json=true",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                return self.jsonResponse([
                    "code": 0,
                    "userId": "777001",
                    "notificationUrl": notificationUrl,
                ])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.url)"])
        }
        let outcome = try await PassportAuth.loginWithPassword(
            email: email, password: "secret", existingDeviceId: deviceId,
            transport: transport, store: store, ownerId: ownerId,
            autoSendOtp: autoSendOtp
        )
        guard case .challenge(let challenge) = outcome else {
            throw NSError(domain: "OtpFlowTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "expected otp challenge"])
        }
        return challenge
    }

    /// 标准 OTP 脚本：authStart → identity/list → verifyEmail probe → sendEmailTicket → verifyEmail → result/check → STS。
    private func makeOtpHandler(
        context: String = "ctx_email_1",
        maskedEmail: String = "ch***@gmail.com",
        verifySuccess: Bool = true,
        verifyErrorCode: Int = 70014,
        sendNeedsCaptcha: Bool = false
    ) -> (MiHttpRequest) throws -> MiHttpResponse {
        return { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "<html>authStart</html>")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 8, "options": [8]],
                    setCookies: ["identity_session=sess_email_1; Domain=.xiaomi.com; Path=/"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": maskedEmail])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                if sendNeedsCaptcha, !(req.body?.contains("icode=ABCD") ?? false) {
                    return self.jsonResponse(["code": 87001, "captchaUrl": "/pass/getCode?icodeType=identity"])
                }
                return self.jsonResponse(["code": 0])
            }
            if req.url.contains("/pass/getCode") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: ["ick": "ick_email_cap"],
                    setCookies: ["ick=ick_email_cap; Domain=.xiaomi.com"],
                    text: "", bytes: Data([1, 2, 3, 4])
                )
            }
            if req.method == "POST" && req.url.contains("/identity/auth/verifyEmail") {
                if !verifySuccess {
                    return self.jsonResponse(["code": verifyErrorCode])
                }
                return self.jsonResponse([
                    "code": 0,
                    "location": "https://account.xiaomi.com/identity/result/check?context=\(context)",
                ])
            }
            if req.url.contains("/identity/result/check") {
                return MiHttpResponse(
                    status: 302, ok: false,
                    headers: [
                        "location": "https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Singapore&ticket=em1",
                        "extension-pragma": "{\"ssecurity\":\"ssec_email_ok\"}",
                    ],
                    setCookies: [
                        "passToken=pt_email_ok; Domain=.xiaomi.com",
                        "userId=777001; Domain=.xiaomi.com",
                        "cUserId=c_777001; Domain=.xiaomi.com",
                    ],
                    text: ""
                )
            }
            if req.url.contains("sts-hlth.io.mi.com/healthapp/sts") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=svc_email_ok; Domain=.hlth.io.mi.com"],
                    text: "ok"
                )
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }
    }

    // MARK: - 用例 1: 正常发送验证码

    func test_sendEmailOtp_success_returnsMaskedTarget() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        let challenge = try await startOtpSession(
            email: "chiehmin@gmail.com",
            notificationUrl: "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_email_1&sid=miothealth",
            transport: transport, store: store
        )
        XCTAssertEqual(challenge.type, "otp")

        transport.setHandler(makeOtpHandler())
        let result = try await OtpFlow.sendEmailOtp(
            email: "chiehmin@gmail.com", transport: transport, store: store
        )
        XCTAssertTrue(result.sent)
        XCTAssertEqual(result.channel, .email)
        XCTAssertEqual(result.availableChannels, [.email])
        XCTAssertEqual(result.maskedTarget, "ch***@gmail.com")
        XCTAssertNil(result.otpSendNeedsCaptcha)
        XCTAssertTrue(result.message?.contains("ch***@gmail.com") ?? false)

        // 校验 /identity/list 携带 context/finalNotificationUrl 及 Referer / Cookie。
        let listReq = try XCTUnwrap(transport.requests.first { $0.url.contains("/identity/list") })
        XCTAssertTrue(listReq.url.contains("context=ctx_email_1"))
        XCTAssertTrue(listReq.url.contains("sid=miothealth"))
        XCTAssertTrue(listReq.url.contains("_locale=en_US"))
        let sendReq = try XCTUnwrap(transport.requests.first { $0.url.contains("/identity/auth/sendEmailTicket") })
        XCTAssertTrue(sendReq.url.contains("_dc="))
        XCTAssertTrue(sendReq.url.contains("sid=miothealth"))
        XCTAssertTrue(sendReq.url.contains("context=ctx_email_1"))
        XCTAssertTrue(sendReq.body?.contains("_flag=8") ?? false)
        XCTAssertTrue(sendReq.body?.contains("_json=true") ?? false)
        XCTAssertTrue(sendReq.body?.contains("retry=0") ?? false)
        XCTAssertTrue(sendReq.headers["X-Requested-With"] == "XMLHttpRequest")
        XCTAssertTrue(sendReq.headers["Referer"]?.contains("/identity/verifyEmail") ?? false)
        // identity_session Cookie 保留。
        XCTAssertTrue(sendReq.headers["Cookie"]?.contains("identity_session=sess_email_1") ?? false)
    }

    // MARK: - 用例 2: 验证码校验成功后换取凭据

    func test_verifyEmailOtp_success_returnsCredentials() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "chiehmin@gmail.com",
            notificationUrl: "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_email_1&sid=miothealth",
            transport: transport, store: store
        )
        transport.setHandler(makeOtpHandler())
        let sent = try await OtpFlow.sendEmailOtp(
            email: "chiehmin@gmail.com", transport: transport, store: store
        )
        XCTAssertTrue(sent.sent)

        let creds = try await OtpFlow.verifyEmailOtp(
            email: "chiehmin@gmail.com", code: "901234", transport: transport, store: store
        )
        XCTAssertEqual(creds.userId, "777001")
        XCTAssertEqual(creds.ssecurity, "ssec_email_ok")
        XCTAssertEqual(creds.serviceToken, "svc_email_ok")
        XCTAssertEqual(creds.passToken, "pt_email_ok")
        XCTAssertEqual(creds.deviceId, "wb_otp_test")
        XCTAssertEqual(creds.region, "sg")
        XCTAssertEqual(creds.cUserId, "c_777001")

        let verifyReq = try XCTUnwrap(transport.requests.first {
            $0.method == "POST" && $0.url.contains("/identity/auth/verifyEmail")
        })
        XCTAssertTrue(verifyReq.body?.contains("_flag=8") ?? false)
        XCTAssertTrue(verifyReq.body?.contains("ticket=901234") ?? false)
        XCTAssertTrue(verifyReq.body?.contains("trust=true") ?? false)
        XCTAssertTrue(verifyReq.url.contains("context=ctx_email_1"))
        XCTAssertTrue(verifyReq.url.contains("_dc="))
        XCTAssertTrue(verifyReq.headers["Cookie"]?.contains("identity_session=sess_email_1") ?? false)
        // 成功后会话被消费。
        XCTAssertNil(store.findLatestChallengeId(forEmail: "chiehmin@gmail.com"))
    }

    // MARK: - 用例 3: 需要图形验证码

    func test_sendEmailOtp_requiresCaptcha_returnsCaptchaImage() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "chiehmin@gmail.com",
            notificationUrl: "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_email_1&sid=miothealth",
            transport: transport, store: store
        )
        transport.setHandler(makeOtpHandler(sendNeedsCaptcha: true))

        let captcha = try await OtpFlow.sendEmailOtp(
            email: "chiehmin@gmail.com", transport: transport, store: store
        )
        XCTAssertFalse(captcha.sent)
        XCTAssertEqual(captcha.otpSendNeedsCaptcha, true)
        XCTAssertEqual(captcha.channel, .email)
        XCTAssertEqual(captcha.maskedTarget, "ch***@gmail.com")
        XCTAssertTrue(captcha.captchaImageBase64?.hasPrefix("data:image/jpeg;base64,") ?? false)

        // 提交验证码后成功发送，并携带 ick 与 icode。
        let sent = try await OtpFlow.sendEmailOtp(
            email: "chiehmin@gmail.com", transport: transport, store: store,
            options: SendOtpOptions(channel: .email, captchaCode: "ABCD", allowChannelFallback: false)
        )
        XCTAssertTrue(sent.sent)
        let sendReq = try XCTUnwrap(transport.requests.last { $0.url.contains("/identity/auth/sendEmailTicket") })
        XCTAssertTrue(sendReq.body?.contains("icode=ABCD") ?? false)
        XCTAssertTrue(sendReq.body?.contains("ick=ick_email_cap") ?? false)
        XCTAssertTrue(sendReq.headers["Cookie"]?.contains("ick=ick_email_cap") ?? false)
    }

    // MARK: - 用例 4: 验证码错误抛出 API 错误并保留会话

    func test_verifyEmailOtp_wrongCode_throwsApiErrorAndKeepsSession() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "chiehmin@gmail.com",
            notificationUrl: "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_email_1&sid=miothealth",
            transport: transport, store: store
        )
        transport.setHandler(makeOtpHandler(verifySuccess: false, verifyErrorCode: 70014))
        _ = try await OtpFlow.sendEmailOtp(
            email: "chiehmin@gmail.com", transport: transport, store: store
        )

        do {
            _ = try await OtpFlow.verifyEmailOtp(
                email: "chiehmin@gmail.com", code: "000000", transport: transport, store: store
            )
            XCTFail("expected MiAuthError.api")
        } catch let error as MiAuthError {
            guard case .api(let code, let message) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertEqual(code, 70014)
            XCTAssertTrue(message.contains("70014"))
        }
        // 会话保留以便重试。
        XCTAssertNotNil(store.findLatestChallengeId(forEmail: "chiehmin@gmail.com"))
    }

    // MARK: - 用例 5: 未发送验证码时拒绝盲校验

    func test_verifyEmailOtp_beforeSend_throwsExpired() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "chiehmin@gmail.com",
            notificationUrl: "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_email_1&sid=miothealth",
            transport: transport, store: store
        )
        transport.setHandler(makeOtpHandler())
        do {
            _ = try await OtpFlow.verifyEmailOtp(
                email: "chiehmin@gmail.com", code: "123456", transport: transport, store: store
            )
            XCTFail("expected MiAuthError.expired")
        } catch let error as MiAuthError {
            guard case .expired(let msg) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(msg.contains("No verification code has been sent"))
        }
    }

    // MARK: - 用例 6: 缺少会话

    func test_verifyEmailOtp_unknownEmail_throwsExpired() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        do {
            _ = try await OtpFlow.verifyEmailOtp(
                email: "nobody@example.com", code: "123456", transport: transport, store: store
            )
            XCTFail("expected MiAuthError.expired")
        } catch let error as MiAuthError {
            guard case .expired = error else { return XCTFail("unexpected error: \(error)") }
        }
    }

    // MARK: - 用例 7: 会话缺失时默认抛 expired（不静默新建）

    func test_sendEmailOtp_missingSession_throwsExpiredByDefault() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        do {
            _ = try await OtpFlow.sendEmailOtp(
                email: "typo@example.com", transport: transport, store: store
            )
            XCTFail("expected MiAuthError.expired")
        } catch let error as MiAuthError {
            guard case .expired = error else { return XCTFail("unexpected error: \(error)") }
        }
        XCTAssertEqual(store.count, 0, "默认不得新建会话")
    }

    // MARK: - 用例 8: owner 隔离（存在其他 owner 会话时抛 expired，即便 createIfMissing）

    func test_sendEmailOtp_ownerMismatch_throwsExpiredWithoutForking() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "owner@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_owner",
            transport: transport, store: store, deviceId: "wb_owner", ownerId: "user-a"
        )
        XCTAssertEqual(store.count, 1)

        // 未传 ownerId（或传其他 owner）→ 不得新建 owner=nil 会话绕过分叉。
        for owner in [nil, "user-b"] as [String?] {
            do {
                _ = try await OtpFlow.sendEmailOtp(
                    email: "owner@example.com", transport: transport, store: store,
                    options: SendOtpOptions(allowChannelFallback: true, createIfMissing: true),
                    ownerId: owner
                )
                XCTFail("expected MiAuthError.expired for owner \(String(describing: owner))")
            } catch let error as MiAuthError {
                guard case .expired = error else {
                    return XCTFail("unexpected error: \(error)")
                }
            }
        }
        XCTAssertEqual(store.count, 1, "不得新建分叉会话")
        XCTAssertNotNil(store.findLatestChallengeId(forEmail: "owner@example.com", ownerId: "user-a"))
    }

    // MARK: - 用例 9: createIfMissing 显式新建无密码 OTP 会话

    func test_sendEmailOtp_createIfMissing_createsSession() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        transport.setHandler { req in
            if req.url.contains("/pass/serviceLogin?sid=miothealth&_json=true") {
                return self.jsonResponse([
                    "_sign": "sign_wl",
                    "qs": "?sid=miothealth&_json=true",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                return self.jsonResponse([
                    "code": 0,
                    "userId": "777001",
                    "notificationUrl": "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_wl&sid=miothealth&flag=8",
                ])
            }
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 8, "options": [8]],
                    setCookies: ["identity_session=sess_wl; Domain=.xiaomi.com"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "wl***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.url)"])
        }

        let result = try await OtpFlow.sendEmailOtp(
            email: "wl@example.com", transport: transport, store: store,
            options: SendOtpOptions(createIfMissing: true)
        )
        XCTAssertTrue(result.sent)
        XCTAssertEqual(result.channel, .email)
        XCTAssertEqual(result.maskedTarget, "wl***@example.com")
        XCTAssertEqual(store.count, 1)
        XCTAssertNotNil(store.findLatestChallengeId(forEmail: "wl@example.com"))
        // 无密码登录必须走 PassportAuth 获取服务端下发的 notificationUrl（含 context）。
        let auth2 = try XCTUnwrap(transport.requests.first { $0.url.contains("/pass/serviceLoginAuth2") })
        XCTAssertTrue(auth2.body?.contains("hash=&") ?? false, "验证码登录应提交空密码 hash")
        XCTAssertTrue(auth2.body?.contains("user=wl%40example.com") ?? false)
        let authStart = try XCTUnwrap(transport.requests.first { $0.url.contains("/identity/authStart") })
        XCTAssertTrue(authStart.url.contains("context=ctx_wl"))
    }

    // MARK: - 用例 10: 仅手机渠道（flag=4）端到端

    func test_phoneOnly_flag4_endToEnd() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        let challenge = try await startOtpSession(
            email: "13800138000",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_phone_1&sid=miothealth&flag=4",
            transport: transport, store: store, deviceId: "wb_phone_test"
        )
        XCTAssertEqual(challenge.type, "otp")

        var authEndCalls = 0
        var seenURLs: [String] = []
        transport.setHandler { req in
            seenURLs.append("\(req.method) \(req.url)")
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "<html>authStart</html>")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 4, "options": [4]],
                    setCookies: ["identity_session=sess_phone; Domain=.xiaomi.com"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyPhone?_flag=4") {
                return self.jsonResponse(["code": 0, "maskedPhone": "+86 138****8888"])
            }
            if req.url.contains("/identity/auth/sendPhoneTicket") {
                XCTAssertTrue(req.body?.contains("_flag=4") ?? false)
                return self.jsonResponse(["code": 0])
            }
            if req.method == "POST" && req.url.contains("/identity/auth/verifyPhone") {
                XCTAssertTrue(req.body?.contains("_flag=4") ?? false)
                XCTAssertTrue(req.body?.contains("ticket=654321") ?? false)
                XCTAssertTrue(req.headers["Cookie"]?.contains("identity_session=sess_phone") ?? false)
                return self.jsonResponse([
                    "code": 0,
                    "location": "https://account.xiaomi.com/identity/result/check?context=ctx_phone_1",
                ])
            }
            if req.url.contains("/identity/result/check") {
                return MiHttpResponse(
                    status: 302, ok: false,
                    headers: ["location": "https://account.xiaomi.com/pass/serviceLoginAuth2/end?ticket=ok"],
                    setCookies: [], text: ""
                )
            }
            if req.url.contains("/pass/serviceLoginAuth2/end") {
                authEndCalls += 1
                if authEndCalls == 1 {
                    return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "<html><title>Xiaomi Account - Tips</title></html>")
                }
                return MiHttpResponse(
                    status: 302, ok: false,
                    headers: [
                        "location": "https://sts-hlth.io.mi.com/healthapp/sts?p_idc=China&ticket=1",
                        "extension-pragma": "{\"ssecurity\":\"ssec_phone_ok\"}",
                    ],
                    setCookies: [
                        "passToken=pt_phone_ok; Domain=.xiaomi.com",
                        "userId=888001; Domain=.xiaomi.com",
                        "cUserId=c_888001; Domain=.xiaomi.com",
                    ],
                    text: ""
                )
            }
            if req.url.contains("sts-hlth.io.mi.com/healthapp/sts") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=svc_phone_ok; Domain=.hlth.io.mi.com"],
                    text: "ok"
                )
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        let sent = try await OtpFlow.sendEmailOtp(
            email: "13800138000", transport: transport, store: store
        )
        XCTAssertTrue(sent.sent)
        XCTAssertEqual(sent.channel, .phone)
        XCTAssertEqual(sent.availableChannels, [.phone])
        XCTAssertEqual(sent.maskedTarget, "+86 138****8888")
        XCTAssertFalse(seenURLs.contains { $0.contains("verifyEmail") || $0.contains("sendEmailTicket") }, "仅手机账号不应触达 email 端点")

        let creds = try await OtpFlow.verifyEmailOtp(
            email: "13800138000", code: "654321", transport: transport, store: store
        )
        XCTAssertEqual(creds.userId, "888001")
        XCTAssertEqual(creds.ssecurity, "ssec_phone_ok")
        XCTAssertEqual(creds.serviceToken, "svc_phone_ok")
        XCTAssertEqual(creds.passToken, "pt_phone_ok")
        XCTAssertEqual(creds.deviceId, "wb_phone_test")
        XCTAssertEqual(creds.region, "cn")
        XCTAssertEqual(creds.cUserId, "c_888001")
        // /identity/list 仅调用一次（未因 verify 重跑）。
        XCTAssertEqual(seenURLs.filter { $0.contains("/identity/list") }.count, 1)
    }

    // MARK: - 用例 11: SMS 87001 自动 fallback 到 email + 保留渠道 1 的 captcha ick

    func test_allowChannelFallback_smsCaptchaFallsBackToEmailAndPreservesIck() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "dual@example.com",
            notificationUrl: "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_dual",
            transport: transport, store: store, deviceId: "wb_dual"
        )
        var smsSendAttempts = 0
        var smsCaptchaBody = ""
        var smsCaptchaCookie = ""
        var captchaImageFetches = 0
        transport.setHandler { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 4, "options": [4, 8]],
                    setCookies: ["identity_session=sess_dual; Domain=.xiaomi.com; Path=/"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyPhone?_flag=4") {
                return self.jsonResponse(["code": 0, "phone": "+886 912****345"])
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "ru***@example.com"])
            }
            if req.url.contains("/identity/auth/sendPhoneTicket") {
                smsSendAttempts += 1
                if req.body?.contains("icode=WXYZ") ?? false {
                    smsCaptchaBody = req.body ?? ""
                    smsCaptchaCookie = req.headers["Cookie"] ?? ""
                    return self.jsonResponse(["code": 0])
                }
                return self.jsonResponse(["code": 87001, "captchaUrl": "/pass/getCode?icodeType=identity"])
            }
            if req.url.contains("/pass/getCode?icodeType=identity") {
                captchaImageFetches += 1
                return MiHttpResponse(
                    status: 200, ok: true, headers: ["ick": "ick_sms_cap"],
                    setCookies: ["ick=ick_sms_cap; Domain=.xiaomi.com"],
                    text: "", bytes: Data([1, 2, 3, 4])
                )
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            if req.method == "POST" && req.url.contains("/identity/auth/verifyPhone") {
                return self.jsonResponse([
                    "code": 0,
                    "location": "https://account.xiaomi.com/identity/result/check?context=ctx_dual",
                ])
            }
            if req.url.contains("/identity/result/check") {
                return MiHttpResponse(
                    status: 302, ok: false,
                    headers: [
                        "location": "https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Singapore",
                        "extension-pragma": "{\"ssecurity\":\"ssec_dual\"}",
                    ],
                    setCookies: [
                        "passToken=pt_dual; Domain=.xiaomi.com",
                        "userId=888002; Domain=.xiaomi.com",
                    ],
                    text: ""
                )
            }
            if req.url.contains("sts-hlth.io.mi.com/healthapp/sts") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=svc_dual; Domain=.hlth.io.mi.com"],
                    text: "ok"
                )
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        // 初始自动发送：SMS 命中 87001 → 自动 fallback 到 email 发送成功（延迟取图，未消耗 ick）。
        let first = try await OtpFlow.sendEmailOtp(
            email: "dual@example.com", transport: transport, store: store,
            options: SendOtpOptions(allowChannelFallback: true)
        )
        XCTAssertTrue(first.sent)
        XCTAssertEqual(first.channel, .email)
        XCTAssertEqual(first.availableChannels, [.phone, .email])
        XCTAssertEqual(first.maskedTarget, "ru***@example.com")
        XCTAssertNil(first.otpSendNeedsCaptcha)
        XCTAssertEqual(captchaImageFetches, 0, "fallback 期间不得提前取图消耗渠道 1 的 ick")

        // 切换到 SMS：需要图形验证码 → 返回图片。
        let smsCap = try await OtpFlow.sendEmailOtp(
            email: "dual@example.com", transport: transport, store: store,
            options: SendOtpOptions(channel: .phone)
        )
        XCTAssertFalse(smsCap.sent)
        XCTAssertEqual(smsCap.otpSendNeedsCaptcha, true)
        XCTAssertEqual(smsCap.channel, .phone)
        XCTAssertEqual(smsCap.maskedTarget, "+886 912****345")
        XCTAssertTrue(smsCap.captchaImageBase64?.hasPrefix("data:image/jpeg;base64,") ?? false)
        XCTAssertEqual(captchaImageFetches, 1)

        // 提交 captcha → 发送 SMS 票据，携带 ick 与 icode。
        let smsSent = try await OtpFlow.sendEmailOtp(
            email: "dual@example.com", transport: transport, store: store,
            options: SendOtpOptions(channel: .phone, captchaCode: "WXYZ")
        )
        XCTAssertTrue(smsSent.sent)
        XCTAssertEqual(smsSent.channel, .phone)
        XCTAssertEqual(smsSendAttempts, 3)
        XCTAssertTrue(smsCaptchaBody.contains("icode=WXYZ"))
        XCTAssertTrue(smsCaptchaCookie.contains("ick=ick_sms_cap"))

        // 校验走 verifyPhone（flag=4）并完成登录。
        let creds = try await OtpFlow.verifyEmailOtp(
            email: "dual@example.com", code: "123456", transport: transport, store: store
        )
        XCTAssertEqual(creds.region, "sg")
        XCTAssertEqual(creds.serviceToken, "svc_dual")
        XCTAssertEqual(creds.ssecurity, "ssec_dual")
    }

    // MARK: - 用例 12: 切渠道后 retry 递增且不重跑 /identity/list

    func test_switchChannel_incrementsRetryAndDoesNotRewarm() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "sw@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_sw",
            transport: transport, store: store, deviceId: "wb_sw"
        )
        var identityListCalls = 0
        var phoneRetrySeen = ""
        var verifiedPath = ""
        var verifiedFlag = ""
        transport.setHandler { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                identityListCalls += 1
                return self.jsonResponse(
                    ["flag": 8, "options": [8, 4]],
                    setCookies: ["identity_session=sess_sw; Domain=.xiaomi.com"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "ab***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyPhone?_flag=4") {
                return self.jsonResponse(["code": 0, "maskedPhone": "+86 139****9999"])
            }
            if req.url.contains("/identity/auth/sendPhoneTicket") {
                let parts = (req.body ?? "").split(separator: "&").map { String($0) }
                for p in parts where p.hasPrefix("retry=") {
                    phoneRetrySeen = String(p.dropFirst("retry=".count))
                }
                return self.jsonResponse(["code": 0])
            }
            if req.method == "POST" && req.url.contains("/identity/auth/verifyPhone") {
                if let comps = URLComponents(string: req.url) {
                    verifiedPath = comps.path
                }
                let parts = (req.body ?? "").split(separator: "&").map { String($0) }
                for p in parts where p.hasPrefix("_flag=") {
                    verifiedFlag = String(p.dropFirst("_flag=".count))
                }
                return self.jsonResponse([
                    "code": 0,
                    "location": "https://account.xiaomi.com/identity/result/check?context=ctx_sw",
                ])
            }
            if req.url.contains("/identity/result/check") {
                return MiHttpResponse(
                    status: 302, ok: false,
                    headers: [
                        "location": "https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Singapore",
                        "extension-pragma": "{\"ssecurity\":\"ssec_sw\"}",
                    ],
                    setCookies: ["passToken=pt_sw; Domain=.xiaomi.com", "userId=888003; Domain=.xiaomi.com"],
                    text: ""
                )
            }
            if req.url.contains("sts-hlth.io.mi.com/healthapp/sts") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=svc_sw; Domain=.hlth.io.mi.com"],
                    text: "ok"
                )
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        let emailRes = try await OtpFlow.sendEmailOtp(
            email: "sw@example.com", transport: transport, store: store
        )
        XCTAssertTrue(emailRes.sent)
        XCTAssertEqual(emailRes.channel, .email)
        XCTAssertEqual(emailRes.availableChannels, [.email, .phone])

        let switched = try await OtpFlow.sendEmailOtp(
            email: "sw@example.com", transport: transport, store: store,
            options: SendOtpOptions(channel: .phone)
        )
        XCTAssertTrue(switched.sent)
        XCTAssertEqual(switched.channel, .phone)
        XCTAssertEqual(switched.maskedTarget, "+86 139****9999")
        XCTAssertEqual(phoneRetrySeen, "1")
        XCTAssertEqual(identityListCalls, 1, "已预热会话不得重跑 /identity/list")

        let creds = try await OtpFlow.verifyEmailOtp(
            email: "sw@example.com", code: "112233", transport: transport, store: store
        )
        XCTAssertEqual(verifiedPath, "/identity/auth/verifyPhone")
        XCTAssertEqual(verifiedFlag, "4")
        XCTAssertEqual(creds.region, "sg")
        XCTAssertEqual(identityListCalls, 1)
    }

    // MARK: - 用例 13: 渠道不可用（66108）从 availableFlags 剔除

    func test_channelUnavailable66108_removedFromAvailableChannels() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "fallback@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_fb",
            transport: transport, store: store
        )
        transport.setHandler { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 4, "options": [4, 8]],
                    setCookies: ["identity_session=sess_fb; Domain=.xiaomi.com"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyPhone?_flag=4") {
                return self.jsonResponse(["code": 66108, "desc": "SMS unavailable"])
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "fb***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        let res = try await OtpFlow.sendEmailOtp(
            email: "fallback@example.com", transport: transport, store: store,
            options: SendOtpOptions(allowChannelFallback: true)
        )
        XCTAssertTrue(res.sent)
        XCTAssertEqual(res.channel, .email)
        XCTAssertEqual(res.availableChannels, [.email], "不可用渠道 4 应被剔除")
        let session = try XCTUnwrap(store.findLatestChallengeId(forEmail: "fallback@example.com").flatMap { store.get($0) })
        XCTAssertEqual(session.availableFlags ?? [], [8])
        XCTAssertEqual(session.activeFlag, 8)
    }

    // MARK: - 用例 14: Attempt 1（loginStep2）回退

    func test_verifyEmailOtp_attempt1LoginStep2() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "s2@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_step2",
            transport: transport, store: store, deviceId: "wb_s2"
        )
        var step2Called = false
        transport.setHandler { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(["flag": 8, "options": [8]])
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "s2***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            if req.method == "POST" && req.url.contains("/identity/auth/verifyEmail") {
                return self.jsonResponse(
                    [
                        "code": 0,
                        "_sign": "step2_sign",
                        "qs": "?sid=miothealth&_json=true",
                        "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                    ],
                    setCookies: ["step1Token=tok_step1; Domain=.xiaomi.com"]
                )
            }
            if req.url.contains("/identity/result/check") {
                // 200 且无 ssecurity → 触发 Attempt 1
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/pass/loginStep2") {
                step2Called = true
                XCTAssertTrue(req.headers["Cookie"]?.contains("step1Token=tok_step1") ?? false)
                XCTAssertTrue(req.body?.contains("code=334455") ?? false)
                XCTAssertTrue(req.body?.contains("trust=true") ?? false)
                return self.jsonResponse([
                    "code": 0,
                    "userId": "888004",
                    "ssecurity": "ssec_step2",
                    "passToken": "pt_step2",
                    "nonce": 424242,
                    "location": "https://sts-hlth.io.mi.com/healthapp/sts?p_idc=Singapore",
                ])
            }
            if req.url.contains("sts-hlth.io.mi.com/healthapp/sts") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=svc_step2; Domain=.hlth.io.mi.com"],
                    text: "ok"
                )
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        // 先经真实发送路径置 ticketSent/sentFlag=8，避免 verify 守卫提前失败。
        let sent = try await OtpFlow.sendEmailOtp(
            email: "s2@example.com", transport: transport, store: store
        )
        XCTAssertTrue(sent.sent)
        let creds = try await OtpFlow.verifyEmailOtp(
            email: "s2@example.com", code: "334455", transport: transport, store: store
        )
        XCTAssertTrue(step2Called)
        XCTAssertEqual(creds.userId, "888004")
        XCTAssertEqual(creds.ssecurity, "ssec_step2")
        XCTAssertEqual(creds.serviceToken, "svc_step2")
        XCTAssertEqual(creds.passToken, "pt_step2")
        XCTAssertEqual(creds.region, "sg")
        XCTAssertEqual(creds.deviceId, "wb_s2")
    }

    // MARK: - 用例 15: Attempt 3（重认证 serviceLoginAuth2）回退

    func test_verifyEmailOtp_attempt3ReauthServiceLoginAuth2() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "a3@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_a3",
            transport: transport, store: store, deviceId: "wb_a3"
        )
        var auth2Calls = 0
        transport.setHandler { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(["flag": 8, "options": [8]])
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "a3***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            if req.method == "POST" && req.url.contains("/identity/auth/verifyEmail") {
                return self.jsonResponse(["code": 0])
            }
            if req.url.contains("/identity/result/check") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/pass/serviceLogin?") && req.url.contains("&d=") {
                // Attempt 2 返回 code 70016 + 新 triplet → 触发 Attempt 3
                return self.jsonResponse([
                    "code": 70016,
                    "_sign": "fresh_sign_a3",
                    "qs": "?sid=miothealth&_json=true",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                auth2Calls += 1
                XCTAssertTrue(req.body?.contains("_sign=fresh_sign_a3") ?? false)
                XCTAssertTrue(req.body?.contains("sid=miothealth") ?? false)
                return self.jsonResponse([
                    "code": 0,
                    "userId": "888005",
                    "ssecurity": "ssec_a3",
                    "passToken": "pt_a3",
                    "nonce": 55555,
                    "location": "https://sts-hlth.io.mi.com/healthapp/sts?p_idc=UnitedStates",
                ])
            }
            if req.url.contains("sts-hlth.io.mi.com/healthapp/sts") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: [:],
                    setCookies: ["miothealth_serviceToken=svc_a3; Domain=.hlth.io.mi.com"],
                    text: "ok"
                )
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        // 先经真实发送路径置 ticketSent/sentFlag=8，避免 verify 守卫提前失败。
        let sent = try await OtpFlow.sendEmailOtp(
            email: "a3@example.com", transport: transport, store: store
        )
        XCTAssertTrue(sent.sent)
        let creds = try await OtpFlow.verifyEmailOtp(
            email: "a3@example.com", code: "778899", transport: transport, store: store
        )
        XCTAssertEqual(auth2Calls, 1)
        XCTAssertEqual(creds.userId, "888005")
        XCTAssertEqual(creds.ssecurity, "ssec_a3")
        XCTAssertEqual(creds.serviceToken, "svc_a3")
        XCTAssertEqual(creds.region, "us")
        XCTAssertEqual(creds.deviceId, "wb_a3")
    }

    // MARK: - 用例 16: 安全设置中间页给出明确引导

    func test_verifyEmailOtp_securitySetupInterstitial() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "setup@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_setup",
            transport: transport, store: store
        )
        transport.setHandler { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(["flag": 8, "options": [8]])
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "su***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            if req.method == "POST" && req.url.contains("/identity/auth/verifyEmail") {
                return self.jsonResponse([
                    "code": 0,
                    "location": "https://account.xiaomi.com/fe/service/setEmail?context=ctx_setup",
                ])
            }
            if req.url.contains("/fe/service/setEmail") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "<html>bind email</html>")
            }
            if req.url.contains("/pass/serviceLogin?") && req.url.contains("&d=") {
                return self.jsonResponse([
                    "code": 70016, "_sign": "s2", "qs": "?sid=miothealth",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                return self.jsonResponse(["code": 70016])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        // 先经真实发送路径置 ticketSent/sentFlag=8，避免 verify 守卫提前失败。
        let sent = try await OtpFlow.sendEmailOtp(
            email: "setup@example.com", transport: transport, store: store
        )
        XCTAssertTrue(sent.sent)
        do {
            _ = try await OtpFlow.verifyEmailOtp(
                email: "setup@example.com", code: "123456", transport: transport, store: store
            )
            XCTFail("expected security setup error")
        } catch let error as MiAuthError {
            guard case .api(_, let message) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(message.contains("security setup"))
            XCTAssertTrue(message.contains("account.xiaomi.com"))
        }
        XCTAssertNil(store.findLatestChallengeId(forEmail: "setup@example.com"))
    }

    // MARK: - 用例 18: 会话缺失时 createIfMissing 走 Passport meta 预取

    func test_sendEmailOtp_createIfMissing_fetchesMetaLoginData() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { req in
            if req.url.contains("/pass/serviceLogin?sid=miothealth&_json=true") {
                return self.jsonResponse([
                    "_sign": "sign_meta",
                    "qs": "?sid=miothealth&_json=true",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                return self.jsonResponse([
                    "code": 0,
                    "userId": "777001",
                    "notificationUrl": "https://account.xiaomi.com/identity/authStart?context=ctx_meta&sid=miothealth&flag=8",
                ])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.url)"])
        }
        do {
            _ = try await OtpFlow.sendEmailOtp(
                email: "meta@example.com", transport: transport, store: store,
                options: SendOtpOptions(createIfMissing: true)
            )
            XCTFail("expected error after meta fetch")
        } catch {
            // meta 与 Passport 无密码登录成功并保存会话，随后 /identity/list 走 fallback 响应（非 JSON 也容忍）。
        }
        let session = try XCTUnwrap(
            store.findLatestChallengeId(forEmail: "meta@example.com").flatMap { store.get($0) }
        )
        XCTAssertEqual(session.meta.sign, "sign_meta")
        XCTAssertEqual(session.meta.qs, "?sid=miothealth&_json=true")
        XCTAssertFalse(session.deviceId.isEmpty)
        XCTAssertTrue(session.notificationUrl?.contains("/identity/authStart") ?? false)
        XCTAssertTrue(transport.requests.contains { $0.url.contains("/pass/serviceLogin?sid=miothealth&_json=true") })
        XCTAssertTrue(transport.requests.contains { $0.url.contains("/pass/serviceLoginAuth2") })
    }

    // MARK: - 用例 19: 同 email 多会话时取最新

    func test_resolveSession_prefersLatestChallenge() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "multi@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_old",
            transport: transport, store: store, deviceId: "wb_old"
        )
        _ = try await startOtpSession(
            email: "multi@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_new",
            transport: transport, store: store, deviceId: "wb_new"
        )
        let latestId = try XCTUnwrap(store.findLatestChallengeId(forEmail: "multi@example.com"))
        let latest = try XCTUnwrap(store.get(latestId))
        XCTAssertEqual(latest.deviceId, "wb_new")
    }

    // MARK: - 用例 20: 同 owner 的 captcha 会话（无 notificationUrl）不阻断 createIfMissing

    func test_sendEmailOtp_createIfMissing_ignoresSameOwnerCaptchaSession() async throws {
        let store = AuthChallengeStore()
        // 模拟 loginWithPassword 87001 图形验证码分支保存的会话（notificationUrl == nil，ownerId == nil）。
        let captchaSession = PendingAuthSession(
            jar: SimpleCookieJar(), email: "cap@example.com", passwordHash: "HASH",
            deviceId: "wb_cap", meta: (sign: "s", qs: "?sid=miothealth&_json=true", callback: DEFAULT_STS_CALLBACK),
            notificationUrl: nil
        )
        store.put(captchaSession, id: "captcha-chal-1")
        XCTAssertEqual(store.count, 1)

        let transport = PassportScriptedTransport { req in
            if req.url.contains("/pass/serviceLogin?sid=miothealth&_json=true") {
                return self.jsonResponse([
                    "_sign": "sign_cap_wl",
                    "qs": "?sid=miothealth&_json=true",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                return self.jsonResponse([
                    "code": 0,
                    "userId": "777001",
                    "notificationUrl": "https://account.xiaomi.com/identity/authStart?context=ctx_cap_wl&sid=miothealth&flag=8",
                ])
            }
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 8, "options": [8]],
                    setCookies: ["identity_session=sess_cap_wl; Domain=.xiaomi.com"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "ca***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.url)"])
        }

        let result = try await OtpFlow.sendEmailOtp(
            email: "cap@example.com", transport: transport, store: store,
            options: SendOtpOptions(createIfMissing: true)
        )
        XCTAssertTrue(result.sent)
        XCTAssertEqual(result.channel, .email)
        XCTAssertEqual(result.maskedTarget, "ca***@example.com")
        // 新会话已创建且与 captcha 会话共存；captcha 会话未被破坏。
        XCTAssertEqual(store.count, 2)
        XCTAssertEqual(store.findLatestChallengeId(forEmail: "cap@example.com", ownerId: nil) != nil, true)
        XCTAssertNotNil(store.get("captcha-chal-1"))
    }

    // MARK: - 用例 17: 非 Xiaomi 重定向被拦截

    func test_fetchFollowingRedirects_blocksNonXiaomiRedirect() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "evil@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_evil",
            transport: transport, store: store
        )
        var evilSeen = false
        transport.setHandler { req in
            if req.url.contains("evil.example.com") {
                evilSeen = true
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "stolen")
            }
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(
                    status: 302, ok: false,
                    headers: ["location": "https://evil.example.com/steal-cookies"],
                    setCookies: [], text: ""
                )
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 8, "options": [8]],
                    setCookies: ["identity_session=sess_evil; Domain=.xiaomi.com"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "ev***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        // 直接调用 fetchFollowingRedirects：恶意跳转不跟随，finalUrl 保持原地址。
        let jar = SimpleCookieJar()
        let followed = try await OtpFlow.fetchFollowingRedirects(
            transport: transport, jar: jar,
            startUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_evil", maxHops: 6
        )
        XCTAssertFalse(evilSeen)
        XCTAssertEqual(followed.finalUrl, "https://account.xiaomi.com/identity/authStart?context=ctx_evil")

        // 非 Xiaomi 起始地址直接抛错。
        do {
            _ = try await OtpFlow.fetchFollowingRedirects(
                transport: transport, jar: jar, startUrl: "https://evil.example.com/authStart", maxHops: 6
            )
            XCTFail("expected blocked host error")
        } catch let error as MiAuthError {
            guard case .network(let msg) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(msg.contains("Blocked unexpected Xiaomi auth URL host"))
        }

        // 完整 send 流程中最终仍使用原 host 的 /identity/list 且未访问恶意 host。
        let res = try await OtpFlow.sendEmailOtp(
            email: "evil@example.com", transport: transport, store: store
        )
        XCTAssertTrue(res.sent)
        XCTAssertFalse(evilSeen)
        let listReq = try XCTUnwrap(transport.requests.first { $0.url.contains("/identity/list") })
        XCTAssertTrue(listReq.url.hasPrefix("https://account.xiaomi.com/identity/list"))
        XCTAssertTrue(listReq.url.contains("context=ctx_evil"))
    }

    // MARK: - 用例 21: 无密码登录被要求图形验证码时返回登录挑战并可带 code 重试

    func test_sendEmailOtp_createIfMissing_loginCaptchaRetry() async throws {
        let store = AuthChallengeStore()
        var auth2Calls = 0
        let transport = PassportScriptedTransport { req in
            if req.url.contains("/pass/serviceLogin?sid=miothealth&_json=true") {
                return self.jsonResponse([
                    "_sign": "sign_lc",
                    "qs": "?sid=miothealth&_json=true",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/getCode") {
                return MiHttpResponse(
                    status: 200, ok: true, headers: ["ick": "ick_login_cap"],
                    setCookies: ["ick=ick_login_cap; Domain=.xiaomi.com"],
                    text: "", bytes: Data([9, 8, 7])
                )
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                auth2Calls += 1
                if auth2Calls == 1 {
                    return self.jsonResponse(["code": 87001, "captchaUrl": "/pass/getCode?icodeType=login"])
                }
                XCTAssertTrue(req.body?.contains("captCode=AB12") ?? false)
                return self.jsonResponse([
                    "code": 0,
                    "userId": "777001",
                    "notificationUrl": "https://account.xiaomi.com/fe/service/identity/authStart?context=ctx_lc&sid=miothealth&flag=8",
                ])
            }
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(
                    ["flag": 8, "options": [8]],
                    setCookies: ["identity_session=sess_lc; Domain=.xiaomi.com"]
                )
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "lc***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.url)"])
        }

        let first = try await OtpFlow.sendEmailOtp(
            email: "lc@example.com", transport: transport, store: store,
            options: SendOtpOptions(createIfMissing: true, existingDeviceId: "wb_lc")
        )
        XCTAssertFalse(first.sent)
        XCTAssertEqual(first.otpSendNeedsCaptcha, true)
        let challenge = try XCTUnwrap(first.loginCaptcha)
        XCTAssertEqual(challenge.type, "captcha")
        XCTAssertTrue(challenge.captchaImageBase64?.hasPrefix("data:image/jpeg;base64,") ?? false)
        // 仅保存图形验证码挑战会话（无 notificationUrl），尚未创建 OTP 会话。
        XCTAssertEqual(store.count, 1)
        XCTAssertNil(store.findLatestChallengeId(forEmail: "lc@example.com"))

        let retried = try await OtpFlow.sendEmailOtp(
            email: "lc@example.com", transport: transport, store: store,
            options: SendOtpOptions(
                createIfMissing: true,
                existingDeviceId: "wb_lc",
                loginCaptchaChallengeId: challenge.challengeId,
                loginCaptchaCode: "AB12"
            )
        )
        XCTAssertTrue(retried.sent)
        XCTAssertEqual(retried.maskedTarget, "lc***@example.com")
        XCTAssertNil(retried.loginCaptcha)
        XCTAssertEqual(store.count, 1)
    }

    // MARK: - 用例 22: 最终 authObj 返回 code 0 但缺 location/ssecurity → 暴露真实拒绝码而非吞成 expired

    func test_verifyEmailOtp_finalAuthObjCodeZero_throwsExpired() async throws {
        let store = AuthChallengeStore()
        let transport = PassportScriptedTransport { _ in self.jsonResponse(["code": -1]) }
        _ = try await startOtpSession(
            email: "zero@example.com",
            notificationUrl: "https://account.xiaomi.com/identity/authStart?context=ctx_zero",
            transport: transport, store: store, deviceId: "wb_zero"
        )
        transport.setHandler { req in
            if req.url.contains("/identity/authStart") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/identity/list") {
                return self.jsonResponse(["flag": 8, "options": [8]])
            }
            if req.method == "GET" && req.url.contains("/identity/auth/verifyEmail?_flag=8") {
                return self.jsonResponse(["code": 0, "maskedEmail": "ze***@example.com"])
            }
            if req.url.contains("/identity/auth/sendEmailTicket") {
                return self.jsonResponse(["code": 0])
            }
            if req.method == "POST" && req.url.contains("/identity/auth/verifyEmail") {
                return self.jsonResponse(["code": 0])
            }
            if req.url.contains("/identity/result/check") {
                return MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "ok")
            }
            if req.url.contains("/pass/serviceLogin?") && req.url.contains("&d=") {
                return self.jsonResponse([
                    "code": 70016, "_sign": "s_zero", "qs": "?sid=miothealth",
                    "callback": "https://sts-hlth.io.mi.com/healthapp/sts",
                ])
            }
            if req.url.contains("/pass/serviceLoginAuth2") {
                return self.jsonResponse(["code": 0, "desc": "not finished"])
            }
            return self.jsonResponse(["code": -1, "desc": "Unexpected \(req.method) \(req.url)"])
        }

        _ = try await OtpFlow.sendEmailOtp(
            email: "zero@example.com", transport: transport, store: store
        )
        do {
            _ = try await OtpFlow.verifyEmailOtp(
                email: "zero@example.com", code: "123456", transport: transport, store: store
            )
            XCTFail("expected api error exposing the real rejection code (70016)")
        } catch let error as MiAuthError {
            // serviceLogin 返回 70016 是服务端最明确的拒绝信号，必须暴露出来而非吞成 expired。
            guard case .api(let code, _) = error, code == 70016 else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }
}
