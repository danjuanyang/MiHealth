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
    private func startOtpSession(
        email: String,
        notificationUrl: String,
        transport: PassportScriptedTransport,
        store: AuthChallengeStore,
        deviceId: String = "wb_otp_test"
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
            transport: transport, store: store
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
}
